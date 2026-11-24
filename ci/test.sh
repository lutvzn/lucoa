#!/bin/sh
# Run the disposable credential-free smoke suite against a built image.
# Usage: sh ci/test.sh IMAGE_TAG
set -eu
cd "$(dirname "$0")/.."
. ci/lib.sh
require_x86_64
detect_engine
image=${1:?usage: sh ci/test.sh IMAGE_TAG}
sh tests/smoke.sh "$image"
summary "Smoke suite passed for \`$image\`."
