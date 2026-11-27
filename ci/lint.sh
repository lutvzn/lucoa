#!/bin/sh
# Static checks: shell/JS syntax, ShellCheck, and hadolint.
# Run `sh ci/install-tools.sh shellcheck hadolint` first (CI does this).
set -eu
cd "$(dirname "$0")/.."
. ci/lib.sh
ci_bin

bash_scripts="tests/soak.sh scripts/supervise.sh"
shell_scripts="build/install-uv.sh build/install-rtk.sh build/install-phonedriver.sh build/install-bw.sh build/install-gh.sh build/install-tea.sh build/install-parakeet.sh build/fetch-hermes.sh
scripts/entrypoint.sh scripts/healthcheck.sh scripts/dashboard-auth.sh scripts/seed-plugins.sh scripts/lucoa-stt.sh
tests/smoke.sh ci/lib.sh ci/install-tools.sh ci/lint.sh ci/build.sh
ci/test.sh ci/scan.sh ci/publish.sh"
js_scripts="ci/bump-versions.mjs"

for script in $shell_scripts; do sh -n "$script"; done
for script in $js_scripts; do node --check "$script"; done
for script in $bash_scripts; do bash -n "$script"; done
python3 -I -c 'import ast, sys; [ast.parse(open(f).read(), f) for f in sys.argv[1:]]' tests/python.py tests/dashboard.py build/hermes-sitecustomize.py
note 'syntax checks passed'

command -v shellcheck >/dev/null || fail 'shellcheck not installed; run sh ci/install-tools.sh shellcheck'
# -x follows `.` includes; -P resolves them relative to the repository root.
# shellcheck disable=SC2086
shellcheck -x -P SCRIPTDIR:. $shell_scripts $bash_scripts
note 'shellcheck passed'

command -v hadolint >/dev/null || fail 'hadolint not installed; run sh ci/install-tools.sh hadolint'
hadolint --config .hadolint.yaml Dockerfile
note 'hadolint passed'
