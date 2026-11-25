#!/bin/sh
set -eu
fail() { printf 'lucoa: %s\n' "$1" >&2; exit 1; }
umask 077

# The default workload ("serve") is Hermes Agent's dashboard and gateway as
# lutvzn (see supervise.sh). Any other command is an override (for example
# /bin/bash or `hermes`) and starts no server. Root is allowed for explicit
# overrides (--user 0 maintenance shells), with a warning.
if [ "${1:-}" = serve ] && [ "$#" -eq 1 ]; then
    [ "$(id -u)" -ne 0 ] || fail 'refusing to run Hermes as root; use the default lutvzn user'
    # SSH was removed on 2026-11-24; the Hermes dashboard is the only way in.
    if env | grep -q '^LUCOA_SSH_'; then
        printf '%s\n' 'lucoa: warning: SSH was removed; LUCOA_SSH_* settings are ignored' >&2
    fi
    unset LUCOA_SSH_AUTHORIZED_KEYS LUCOA_SSH_AUTHORIZED_KEYS_FILE LUCOA_SSH_ENABLED
    for dir in "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_RUNTIME_DIR" "$HERMES_HOME"; do
        mkdir -p "$dir"
        [ "$(stat -c %u "$dir")" = "$(id -u)" ] || fail "directory is not owned by the runtime user: $dir"
        chmod 700 "$dir"
        [ -w "$dir" ] || fail "directory is not writable: $dir"
    done
    [ -w /workspace ] || fail '/workspace is not writable; fix mount ownership on the host'

    # A dashboard on a non-loopback address needs a sign-in (see
    # dashboard-auth.sh); without one the container does not start.
    /usr/local/lib/lucoa/dashboard-auth.sh || fail 'could not set up the dashboard sign-in'
    # Place rtk's Hermes plugin (see seed-plugins.sh). It never stops the start.
    /usr/local/lib/lucoa/seed-plugins.sh || printf '%s\n' 'lucoa: warning: plugin setup failed' >&2

    # Dashboard and gateway run in the foreground; SIGTERM stops them with exit 0.
    exec /usr/local/lib/lucoa/supervise.sh
fi

if [ "$(id -u)" -eq 0 ]; then
    printf '%s\n' 'lucoa: warning: running a command override as root; prefer the default lutvzn user' >&2
fi
# Overrides skip the setup above, but some tools fail when XDG_RUNTIME_DIR
# names a missing directory. Create it best-effort (private).
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ ! -e "$XDG_RUNTIME_DIR" ]; then
    mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null && chmod 700 "$XDG_RUNTIME_DIR" 2>/dev/null || true
fi
exec "$@"
