#!/bin/sh
# Readiness probe: the Hermes dashboard is listening on TCP 8787 (0x2253). Reads /proc
# instead of connecting, so it adds no HTTP requests.
set -eu
listening() {
    awk -v port=":$1" 'FNR > 1 && substr($2, length($2) - 4) == port && $4 == "0A" { found = 1 } END { exit !found }' \
        /proc/net/tcp /proc/net/tcp6 2>/dev/null
}
if ! listening 2253; then
    echo 'lucoa: the Hermes dashboard is not listening on port 8787' >&2
    exit 1
fi
