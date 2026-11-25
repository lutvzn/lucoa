#!/bin/bash
# Default workload, started by entrypoint.sh after it has checked directories
# and the dashboard sign-in. Runs Hermes Agent as lutvzn:
#   - `hermes dashboard` on 0.0.0.0:8787: the web UI (chat, sessions, config,
#     cron, skills), behind its username/password sign-in. It is the only way
#     into the container: there is no SSH.
#   - `hermes gateway run`: the cron scheduler and any messaging platforms the
#     owner configures (Telegram, Discord, ...). It opens no inbound port.
# SIGTERM/SIGINT/SIGHUP stop both and exit 0. If either exits on its own, the
# other is stopped and the container exits 1 so the engine's restart policy
# applies.
set -u

port=8787
stopping=0
pids=()

# shellcheck disable=SC2329 # called by the trap below
stop() {
    stopping=1
    kill -TERM "${pids[@]}" 2>/dev/null || true
}
trap stop TERM INT HUP

cd /workspace || exit 1
# lucoa's generated sign-in, when the owner has not set one (dashboard-auth.sh),
# goes to the dashboard process only.
(
    auth_env=$XDG_RUNTIME_DIR/dashboard-auth.env
    if [ -f "$auth_env" ]; then
        set -a
        # shellcheck source=/dev/null
        . "$auth_env"
        set +a
        rm -f "$auth_env"
    fi
    exec hermes dashboard --host 0.0.0.0 --port "$port" --no-open </dev/null
) &
pids+=("$!")
# The dashboard's public URL is for the dashboard only. The gateway runs its own
# private web listener on 127.0.0.1 and, in Hermes 0.23.4, applies that URL to
# it too: it then requires a sign-in it does not have and exits.
env -u HERMES_DASHBOARD_PUBLIC_URL hermes gateway run </dev/null &
pids+=("$!")

# Return when either exits, or a signal arrives.
wait -n "${pids[@]}"
rc=$?
if [ "$stopping" -eq 0 ]; then
    printf 'lucoa: a Hermes service exited unexpectedly (status %s); stopping the container\n' "$rc" >&2
    stopping=1
    kill -TERM "${pids[@]}" 2>/dev/null || true
    wait "${pids[@]}" 2>/dev/null
    exit 1
fi
# Wait for both to finish, also through repeated signals.
for pid in "${pids[@]}"; do
    while kill -0 "$pid" 2>/dev/null; do
        wait "$pid"
    done
done
exit 0
