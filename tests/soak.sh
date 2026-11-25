#!/usr/bin/env bash
# Optional bounded readiness soak; no provider requests and no published ports.
set -euo pipefail

seconds=${LUCOA_SOAK_SECONDS:-}
if ! [[ $seconds =~ ^[0-9]+$ ]] || (( seconds < 1 || seconds > 86400 )); then
    echo 'FAIL: soak duration must be 1..86400 seconds' >&2
    exit 1
fi

server_pid=$(pgrep -o -u "$(id -u)" -f 'dashboard --host 0\.0\.0\.0 --port 8787') || { echo 'FAIL: Hermes dashboard process not found' >&2; exit 1; }
pgrep -o -u "$(id -u)" -f ' gateway run$' >/dev/null || { echo 'FAIL: Hermes gateway process not found' >&2; exit 1; }

rss() { awk '/^VmRSS:/ { print $2 }' "/proc/$server_pid/status"; }
initial=$(rss)
start=$SECONDS
checks=0
while (( SECONDS - start < seconds )); do
    /usr/local/lib/lucoa/healthcheck.sh || { echo 'FAIL: readiness check failed' >&2; exit 1; }
    kill -0 "$server_pid" || { echo 'FAIL: the dashboard process was replaced' >&2; exit 1; }
    checks=$((checks + 1))
    sleep 2
done
echo "PASS: $((SECONDS - start))s readiness soak, $checks checks, server RSS $initial -> $(rss) KiB (short observation, not a leak/24h stability proof)"
