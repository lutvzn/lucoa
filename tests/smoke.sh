#!/bin/sh
# Builds are separate: CONTAINER_ENGINE=podman sh tests/smoke.sh localhost/lucoa:local
# Single-quoted programs below intentionally expand inside the container.
# shellcheck disable=SC2016
set -eu
cd "$(dirname "$0")/.."
engine=${CONTAINER_ENGINE:-docker}
image=${1:-lucoa:local}
name="lucoa-smoke-$$"
home="${name}-home"
workspace="${name}-workspace"
restored="${name}-restored"
tmp=$(mktemp -d)
cleanup() {
    "$engine" rm -f "$name" >/dev/null 2>&1 || true
    "$engine" volume rm "$home" "$workspace" "$restored" >/dev/null 2>&1 || true
    rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM
run() { "$engine" run --rm --cap-drop=ALL --security-opt=no-new-privileges "$@"; }

"$engine" image inspect "$image" --format '{{json .Config.Healthcheck}}' | grep -q '/usr/local/lib/lucoa/healthcheck.sh'
configured_user=$("$engine" image inspect "$image" --format '{{.Config.User}}')
case "$configured_user" in ''|root|0|0:*) echo 'FAIL: image default user is root/unset' >&2; exit 1 ;; esac
run --network=none "$image" sh -eu -c '
    . /opt/lucoa/versions.env
    test "$(id -u)" = 5997
    grep -q "^ID=debian$" /etc/os-release
    grep -q "^VERSION_CODENAME=trixie$" /etc/os-release
    for tool in hermes git rg bash python3 node npm npx ffmpeg ffprobe uv uvx rtk phonedriver adb bw gh tea parakeet-cli lucoa-stt flock ip ss dig sqlite3 rsync pdftotext jq less ssh ps tar; do command -v "$tool" >/dev/null; done
    printf "{\"ok\":true}" | jq -e .ok >/dev/null
    hermes --version | head -n 1 | grep -q "^Hermes Agent v$HERMES_VERSION "
    # Built like the official image: no .git, the commit is in the install stamp.
    test ! -e /opt/hermes/.git
    jq -e --arg c "$HERMES_COMMIT" ".commit == \$c and .distribution == \"docker\" and .updateMechanism == \"external\"" \
        /opt/hermes/install-stamp.json >/dev/null
    hermes --version | grep -q "$(printf %.8s "$HERMES_COMMIT")"
    test "$(cat /opt/hermes/.install_method)" = docker
    jq -e --arg c "$HERMES_COMMIT" ".manager == \"docker\" and .revision == \$c" /etc/hermes/image-provenance.json >/dev/null
    # Only build outputs: no tests, docs site, desktop app, dev node_modules or uv cache.
    for path in .git tests website apps/desktop uv-cache web/node_modules ui-tui/node_modules; do
        test ! -e "/opt/hermes/$path"
    done
    # Root owns the install; lutvzn cannot change it.
    test "$(stat -c %u /opt/hermes /opt/hermes/.venv/bin/hermes /opt/hermes/install-stamp.json | sort -u)" = 0
    test ! -w /opt/hermes; test ! -w /opt/hermes/.venv; test ! -w /opt/hermes/tools
    test -z "$(find /opt/hermes -perm /022 ! -type l -print -quit)"
    # The Hermes home holds no copy of the runtime.
    test ! -e "$HERMES_HOME/tools"
    test -s "$HERMES_TUI_DIR/dist/entry.js"
    test -s "$HERMES_WEB_DIST/index.html"
    rtk --version | grep -q "^rtk $RTK_VERSION$"
    test -s /opt/lucoa/share/rtk/LICENSE
    test "$(phonedriver version)" = "phonedriver $PHONEDRIVER_VERSION"
    test -s /opt/lucoa/share/phonedriver/LICENSE; test -s /opt/lucoa/share/phonedriver/NOTICE
    grep -q "^name: phonedriver$" /opt/lucoa/skills/phonedriver/SKILL.md
    adb version | grep -q "^Android Debug Bridge"
    # bw runs offline as lutvzn and keeps its data in the home, not in /opt/lucoa.
    test "$(bw --version 2>/dev/null)" = "$BW_VERSION"
    test -s /opt/lucoa/share/bw/LICENSE_GPL.txt
    # bw is the npm package on the Hermes Node.js: no second Node runtime, no source maps.
    test "$(readlink /opt/lucoa/bin/bw)" = ../lib/bw/node_modules/@bitwarden/cli/build/bw.js
    test "$(head -n 1 /opt/lucoa/bin/bw)" = "#!/usr/bin/env node"
    test -z "$(find /opt/lucoa/lib/bw -name "*.map" -o -name "node" -type f)"
    bw status 2>/dev/null | jq -e ".status == \"unauthenticated\"" >/dev/null
    test -f "$XDG_CONFIG_HOME/Bitwarden CLI/data.json"
    hermes vault sources 2>/dev/null | grep -q "^ *Bitwarden  *detected"
    gh --version | grep -q "^gh version $GH_VERSION "
    test -s /opt/lucoa/share/gh/LICENSE
    test "$GH_TELEMETRY" = 0; test "$GH_NO_UPDATE_NOTIFIER" = 1
    tea --version | grep -q "Version: .*$TEA_VERSION"
    test -s /opt/lucoa/share/tea/LICENSE
    # parakeet-cli runs on the libraries in the image; its model is not in the image.
    # Offline, lucoa-stt fails cleanly on the download and leaves no partial file.
    parakeet-cli --help >/dev/null 2>&1
    test -s /opt/lucoa/share/whisper.cpp/LICENSE
    lucoa-stt --help | grep -q "^lucoa-stt: transcribe speech"
    ffmpeg -nostdin -loglevel error -f lavfi -i anullsrc=r=16000:cl=mono -t 1 /tmp/silence.wav
    if lucoa-stt /tmp/silence.wav 2>/tmp/stt.err; then exit 1; fi
    grep -q "model download failed" /tmp/stt.err
    test -z "$(find "$HERMES_HOME/cache/parakeet" -type f ! -name .lock)"
    test "$(stat -c %a "$HERMES_HOME/cache/parakeet")" = 700
    # Network and file tools work unprivileged offline.
    ip -o link show lo | grep -q "lo:"
    ss -ltn >/dev/null
    dig -v 2>&1 | grep -q "^DiG 9\."
    test "$(sqlite3 /tmp/t.db "create table t(x); insert into t values (42); select x from t;")" = 42
    mkdir /tmp/rsync-out; rsync -a /opt/lucoa/versions.env /tmp/rsync-out/; cmp /opt/lucoa/versions.env /tmp/rsync-out/versions.env
    python3 -I - /tmp/t.pdf <<"PY"
import sys
objs = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 100] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
        None, b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
text = b"BT /F1 12 Tf 20 50 Td (lucoa pdftotext) Tj ET"
objs[3] = b"<< /Length %d >>\nstream\n%s\nendstream" % (len(text), text)
out, offsets = bytearray(b"%PDF-1.4\n"), []
for n, body in enumerate(objs, 1):
    offsets.append(len(out)); out += b"%d 0 obj\n%s\nendobj\n" % (n, body)
xref = len(out)
out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1) + b"".join(b"%010d 00000 n \n" % o for o in offsets)
out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)
open(sys.argv[1], "wb").write(out)
PY
    pdftotext /tmp/t.pdf - | grep -q "^lucoa pdftotext$"
    # poppler gets plain gpg, not the gnupg suite and its agents.
    for tool in gpg-agent dirmngr gpgsm pinentry-curses; do if command -v "$tool" >/dev/null; then exit 1; fi; done
    if command -v getcap >/dev/null; then test -z "$(getcap -r /usr 2>/dev/null)"; fi
    # No browser: Chromium was dropped on 2026-11-24.
    test ! -e /etc/hermes/chromium-executable-path
    test -z "$(find /opt/hermes/tools -maxdepth 1 -iname "chrom*" -print -quit)"
    for bin in chromium chromium-browser google-chrome; do
        if command -v "$bin" >/dev/null; then echo "unexpected browser in image: $bin" >&2; exit 1; fi
    done
    python3 --version >/dev/null; uv --version >/dev/null; uvx --version >/dev/null
    node --version >/dev/null; ffmpeg -version >/dev/null; rg --version >/dev/null
    # python3 and rg are Hermes own, as in the official image; no Debian Python.
    for tool in python3 rg node ffmpeg; do
        case "$(readlink -f "$(command -v "$tool")")" in /opt/hermes/tools/*) ;; *) exit 1 ;; esac
    done
    test ! -e /usr/bin/python3
    # Data moved from the official image keeps working at /opt/data.
    test "$(readlink /opt/data)" = "$HERMES_HOME"
    test "$MALLOC_ARENA_MAX" = 2
    for bin in sudo doas su sshd dropbear dropbearkey claude pi pi-pocket donsetch fnm bun hc herdr-core podman podman-remote tmux gcc cc s6-svscan docker; do
        if command -v "$bin" >/dev/null; then echo "unexpected tool in image: $bin" >&2; exit 1; fi
    done
    test ! -e /opt/lucoa/ovis
    test ! -e /opt/lucoa/agents
    test ! -e /opt/lucoa/fnm
    test ! -e /opt/lucoa/lib/donsetch
    test ! -e /usr/lib/openssh/sftp-server; test ! -e /usr/lib/sftp-server
    test -z "$(find /bin /sbin /usr -type f -perm /6000 -print)"
    test -w /opt/lucoa; test -w "$HOME"; test -w /workspace
'
run -i --network=none "$image" python3 - < tests/python.py

# rtk's Hermes plugin: its seeding rules, and its hook rewriting a terminal command.
run --network=none "$image" sh -eu -c '
    export HERMES_HOME=/tmp/seed-home XDG_STATE_HOME=/tmp/seed-state
    plugin=$HERMES_HOME/plugins/rtk-rewrite
    seed() { /usr/local/lib/lucoa/seed-plugins.sh 2>>/tmp/seed.log; }
    seed; test -f "$plugin/__init__.py"; test -f "$plugin/plugin.yaml"
    grep -q "off until the owner runs: hermes plugins enable rtk-rewrite" /tmp/seed.log
    test ! -e "$HERMES_HOME/config.yaml" # never enabled by the image
    printf "# owner edit\n" >>"$plugin/__init__.py"; seed; grep -q "owner edit" "$plugin/__init__.py"
    rm -rf "$plugin"; seed; test ! -e "$plugin"
    rm -rf "$XDG_STATE_HOME"; seed; test -f "$plugin/__init__.py"
    # An unedited copy from an older image is replaced.
    printf "# older image\n" >>"$plugin/__init__.py"
    sum=$(cd "$plugin" && find . -type f ! -path "*/__pycache__/*" | LC_ALL=C sort | while IFS= read -r f; do
        printf "%s  %s\n" "$(sha256sum <"$f" | cut -d" " -f1)" "$f"; done | sha256sum | cut -d" " -f1)
    printf "%s\n" "$sum" >"$XDG_STATE_HOME/lucoa/rtk-rewrite.sha256"
    seed; if grep -q "older image" "$plugin/__init__.py"; then exit 1; fi
    python3 -I - "$plugin" <<"EOF"
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("rtk_rewrite", pathlib.Path(sys.argv[1]) / "__init__.py")
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
args = {"command": "git status"}
module._pre_tool_call(tool_name="terminal", args=args)
assert args["command"] == "rtk git status", args
other = {"command": "git status"}
module._pre_tool_call(tool_name="read_file", args=other)
assert other["command"] == "git status", other
EOF
'
# The capmonster plugin: placed off; once enabled it loads, records the key
# pointer that withholds CAPMONSTER_API_KEY from terminal commands, offers its
# tool only with a key, and needs an open page. No network: nothing reaches
# CapMonster.
run --network=none "$image" sh -eu -c '
    export HERMES_HOME=/tmp/seed-home XDG_STATE_HOME=/tmp/seed-state
    /usr/local/lib/lucoa/seed-plugins.sh 2>/tmp/seed.log
    grep -q "off until the owner runs: hermes plugins enable capmonster" /tmp/seed.log
    test -f "$HERMES_HOME/plugins/capmonster/plugin.yaml"; test ! -e "$HERMES_HOME/config.yaml"
    hermes plugins enable capmonster >/dev/null 2>&1
    if hermes capmonster status >/tmp/status 2>&1; then exit 1; fi
    grep -q "CAPMONSTER_API_KEY: not set" /tmp/status; grep -q "terminal commands: yes" /tmp/status
    cd /tmp && /opt/hermes/.venv/bin/python - <<"PY"
import json, os, sys
sys.path.insert(0, "/opt/hermes")
from hermes_cli.plugins import get_plugin_manager
get_plugin_manager().discover_and_load()
from tools.registry import registry
from tools.environments.local import _sanitize_subprocess_env
entry = registry.get_entry("browser_solve_captcha")
assert entry is not None and entry.toolset == "capmonster"
assert entry.check_fn() is False
os.environ["CAPMONSTER_API_KEY"] = "smoke-test-key"
assert entry.check_fn() is True
assert "CAPMONSTER_API_KEY" not in _sanitize_subprocess_env(dict(os.environ))
result = json.loads(entry.handler({}, task_id="smoke"))
assert result["success"] is False and "browser_navigate" in result["error"], result
PY
'
# PhoneDriver: its skill's seeding rules; its MCP server answers over stdio and
# lists its tools; its daemon starts adb's server on loopback only. No phone is
# attached here, so devices is empty.
run --network=none "$image" sh -eu -c '
    export HERMES_HOME=/tmp/seed-home XDG_STATE_HOME=/tmp/seed-state
    skill=$HERMES_HOME/skills/phonedriver/SKILL.md
    seed() { /usr/local/lib/lucoa/seed-plugins.sh 2>>/tmp/seed.log; }
    seed; grep -q "^name: phonedriver$" "$skill"
    grep -q "placed Hermes skill $HERMES_HOME/skills/phonedriver" /tmp/seed.log
    test -f "$XDG_STATE_HOME/lucoa/skills-phonedriver.sha256"
    printf "owner edit\n" >>"$skill"; seed; grep -q "owner edit" "$skill"
    rm -rf "${skill%/*}"; seed; test ! -e "$skill"
    python3 -I - <<"PY"
import json, subprocess
p = subprocess.Popen(["phonedriver", "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
def send(m): p.stdin.write(json.dumps(m) + "\n"); p.stdin.flush()
def reply(i):
    while True:
        m = json.loads(p.stdout.readline())
        if m.get("id") == i: return m["result"]
send({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18",
      "capabilities": {"elicitation": {}}, "clientInfo": {"name": "lucoa-smoke", "version": "0"}}})
assert reply(1)["serverInfo"]["name"] == "phonedriver"
send({"jsonrpc": "2.0", "method": "notifications/initialized"})
send({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
names = {t["name"] for t in reply(2)["tools"]}
assert {"devices", "snapshot", "tap", "type", "launch"} <= names, names
send({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "devices", "arguments": {}}})
reply(3)
p.stdin.close(); p.wait(timeout=10)
PY
    phonedriver doctor >/tmp/doctor.txt 2>&1 || true
    grep -q "^ok  *adb server" /tmp/doctor.txt
    grep -q "^ok  *daemon socket  *$XDG_RUNTIME_DIR/phonedriver/daemon.sock mode 600" /tmp/doctor.txt
    # adb listens on 127.0.0.1:5037 (0x13AD) and nothing else listens.
    test "$(awk "NR > 1 && \$4 == \"0A\" { print \$2 }" /proc/net/tcp /proc/net/tcp6 | sort -u)" = 0100007F:13AD
    adb devices | grep -q "^List of devices attached"
    phonedriver daemon stop >/dev/null; adb kill-server
'

# The owner's own sign-in wins: lucoa then creates none.
run --network=none "$image" sh -eu -c '
    auth() { HERMES_HOME=$1 XDG_STATE_HOME=$1/state XDG_RUNTIME_DIR=$1/run \
        /usr/local/lib/lucoa/dashboard-auth.sh 2>/dev/null; }
    mkdir -p /tmp/a/run /tmp/b/run /tmp/c/run
    printf "dashboard:\n  basic_auth:\n    username: me\n    password_hash: scrypt\$x\n" >/tmp/a/config.yaml
    auth /tmp/a
    printf "HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=owner-chosen\n" >/tmp/b/.env
    auth /tmp/b
    HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH=x auth /tmp/c
    for d in a b c; do test ! -e /tmp/$d/state/lucoa; test -z "$(ls -A /tmp/$d/run)"; done
    # An empty password_hash elsewhere in config.yaml is not a sign-in.
    mkdir -p /tmp/d/run
    printf "other:\n  password_hash: scrypt\$x\ndashboard:\n  basic_auth:\n    password_hash: \"\"\n" >/tmp/d/config.yaml
    auth /tmp/d
    test -s /tmp/d/state/lucoa/dashboard-password; test -s /tmp/d/run/dashboard-auth.env
'

# Root is opt-in for command overrides only (with a warning); never for the server.
"$engine" run --rm --user 0 "$image" id -u >"$tmp/root-override.log" 2>&1
grep -qx 0 "$tmp/root-override.log"
grep -q 'warning: running a command override as root' "$tmp/root-override.log"
if "$engine" run --rm --user 0 "$image" >"$tmp/root.log" 2>&1; then
    echo 'FAIL: Hermes started as root' >&2; exit 1
fi
grep -q 'refusing to run Hermes as root' "$tmp/root.log"

"$engine" volume create "$home" >/dev/null
"$engine" volume create "$workspace" >/dev/null
# The first start passes an old SSH setting: it is ignored with a warning.
start() {
    "$engine" run -d --name "$name" --init --cap-drop=ALL --security-opt=no-new-privileges \
        -e "LUCOA_SSH_AUTHORIZED_KEYS=${1:-}" -e HERMES_DASHBOARD_PUBLIC_URL=https://lucoa.example \
        -v "$home:/home/lutvzn" -v "$workspace:/workspace" "$image" >/dev/null
}
ready() {
    i=0
    until "$engine" exec "$name" /usr/local/lib/lucoa/healthcheck.sh >/dev/null 2>&1; do
        i=$((i + 1))
        if [ "$i" -ge 90 ]; then
            echo 'FAIL: dashboard did not become ready' >&2
            "$engine" logs "$name" >&2
            exit 1
        fi
        sleep 1
    done
}
dashboard_check() {
    "$engine" cp tests/dashboard.py "$name:/tmp/lucoa-dashboard.py"
    "$engine" exec "$name" python3 -I /tmp/lucoa-dashboard.py
}
# The generated password must never reach the log.
no_password_in_log() {
    "$engine" logs "$name" >"$tmp/container.log" 2>&1
    if "$engine" exec "$name" sh -c 'cat "$XDG_STATE_HOME/lucoa/dashboard-password"' |
        grep -qFf - "$tmp/container.log"; then
        echo 'FAIL: the dashboard password is in the container log' >&2; exit 1
    fi
}
stop_cleanly() {
    "$engine" stop -t 20 "$name" >/dev/null
    exit_code=$("$engine" inspect "$name" --format '{{.State.ExitCode}}')
    [ "$exit_code" = 0 ] || { echo "FAIL: nonzero shutdown: $exit_code" >&2; "$engine" logs "$name" >&2; exit 1; }
}
start 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGx1Y29hLXNtb2tlLWlnbm9yZWQta2V5LTAwMDAwMDAwMA lucoa-smoke'
ready
"$engine" logs "$name" 2>&1 | grep -q 'SSH was removed; LUCOA_SSH_\* settings are ignored' \
    || { echo 'FAIL: no warning for an old SSH setting' >&2; exit 1; }
"$engine" logs "$name" 2>&1 | grep -q 'created the Hermes dashboard sign-in' \
    || { echo 'FAIL: no dashboard sign-in notice' >&2; exit 1; }
if "$engine" logs "$name" 2>&1 | grep -q 'publication failed'; then
    echo 'FAIL: Hermes could not publish its launcher' >&2; exit 1
fi
if [ "${LUCOA_SOAK_SECONDS:-0}" != 0 ]; then
    export LUCOA_SOAK_SECONDS
    "$engine" cp tests/soak.sh "$name:/tmp/lucoa-soak.sh"
    "$engine" exec -e LUCOA_SOAK_SECONDS "$name" bash /tmp/lucoa-soak.sh
fi
"$engine" exec "$name" sh -eu -c '
    for dir in "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$XDG_RUNTIME_DIR" "$HERMES_HOME"; do
        test -w "$dir"; test "$(stat -c %a "$dir")" = 700
    done
    test "$(stat -c %u:%a "$XDG_STATE_HOME/lucoa/dashboard-password")" = 5997:600
    test "$(stat -c %u:%a "$XDG_STATE_HOME/lucoa/dashboard-auth.env")" = 5997:600
    # Hermes uses the image tool store, and the sign-in scratch home left no copy.
    test "$(jq -r .runtimeDir /opt/hermes/install-stamp.json)" = /opt/hermes/tools
    test ! -e "$HERMES_HOME/tools"
    grep -q "^HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH='"'"'scrypt" "$XDG_STATE_HOME/lucoa/dashboard-auth.env"
    test ! -e "$XDG_RUNTIME_DIR/dashboard-auth.env" # read once by supervise.sh
    # The hash and signing secret stay out of config.yaml, which /api/config serves.
    if [ -e "$HERMES_HOME/config.yaml" ]; then
        test "$(stat -c %u:%a "$HERMES_HOME/config.yaml")" = 5997:600
        if grep -Eq "^[[:space:]]+(password_hash|secret):" "$HERMES_HOME/config.yaml"; then exit 1; fi
    fi
    test -f "$HERMES_HOME/plugins/rtk-rewrite/__init__.py"
    grep -q "^name: phonedriver$" "$HERMES_HOME/skills/phonedriver/SKILL.md"
    test ! -e "$HOME/.ssh/authorized_keys"
    test -z "$(ps -eo comm= | grep -E "^(dropbear|sshd|sftp-server)$")"
    # Only the dashboard listens beyond loopback: 8787. (The gateway keeps a
    # shutdown-watchdog socket on 127.0.0.1.)
    test "$(awk "NR > 1 && \$4 == \"0A\" && \$2 !~ /^(0100007F|0{24}01000000):/ { print \$2 }" \
        /proc/net/tcp /proc/net/tcp6 | sed "s/.*://" | sort -u)" = 2253
    # hermes is the venv console script: Python runs it with these arguments.
    dashboard=$(pgrep -o -f "dashboard --host 0\.0\.0\.0 --port 8787")
    gateway=$(pgrep -o -f " gateway run$")
    # podman exec carries the container config env; check the services'"'"' own.
    for pid in $dashboard $gateway; do
        test "$(stat -c %u "/proc/$pid")" = 5997
        if tr "\0" "\n" < "/proc/$pid/environ" | grep -q "^LUCOA_SSH_"; then exit 1; fi
    done
    # Only the dashboard gets the sign-in settings.
    tr "\0" "\n" < "/proc/$dashboard/environ" | grep -q "^HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH="
    if tr "\0" "\n" < "/proc/$gateway/environ" | grep -q "^HERMES_DASHBOARD_"; then exit 1; fi
    test -z "$(ps -eo user=,args= | grep -v "^lutvzn ")"
    printf home-persist > "$HOME/.lucoa-smoke"
    printf workspace-persist > /workspace/.lucoa-smoke
'
dashboard_check
no_password_in_log
hash_before=$("$engine" exec "$name" sh -c 'sha256sum < "$XDG_STATE_HOME/lucoa/dashboard-auth.env"')
stop_cleanly
"$engine" rm "$name" >/dev/null
start
ready
"$engine" exec "$name" sh -eu -c '
    test "$(cat "$HOME/.lucoa-smoke")" = home-persist
    test "$(cat /workspace/.lucoa-smoke)" = workspace-persist
    # Files Hermes copied into the home (its bundled skills) are readable by a new
    # container: they do not keep the SELinux label of the container that copied them.
    test -n "$(find "$HERMES_HOME/skills" -name SKILL.md | head -n 1)"
    find "$HERMES_HOME/skills" -type f -exec cat {} + >/dev/null
'
# The sign-in persists in the home volume: it is not created again.
if "$engine" logs "$name" 2>&1 | grep -q 'created the Hermes dashboard sign-in'; then
    echo 'FAIL: the dashboard sign-in was created again after recreation' >&2; exit 1
fi
[ "$("$engine" exec "$name" sh -c 'sha256sum < "$XDG_STATE_HOME/lucoa/dashboard-auth.env"')" = "$hash_before" ] \
    || { echo 'FAIL: the dashboard password changed after recreation' >&2; exit 1; }
dashboard_check
no_password_in_log
# If a service exits by itself, the container stops with status 1.
"$engine" exec "$name" sh -c 'kill -TERM "$(pgrep -o -f " gateway run$")"'
i=0
while [ "$("$engine" inspect "$name" --format '{{.State.Running}}')" = true ]; do
    i=$((i + 1)); [ "$i" -lt 30 ] || { echo 'FAIL: container kept running after the gateway exited' >&2; exit 1; }
    sleep 1
done
exit_code=$("$engine" inspect "$name" --format '{{.State.ExitCode}}')
[ "$exit_code" = 1 ] || { echo "FAIL: exit status after a service exit was $exit_code, not 1" >&2; exit 1; }
"$engine" logs "$name" 2>&1 | grep -q 'a Hermes service exited unexpectedly'
"$engine" rm "$name" >/dev/null
# Documented backup/restore: stream a stopped volume through tar via stdout/stdin.
run -v "$home:/home/lutvzn:ro" "$image" tar -C /home/lutvzn -cf - . > "$tmp/home.tar"
tar -tf "$tmp/home.tar" | grep -qx './.lucoa-smoke'
"$engine" volume create "$restored" >/dev/null
run -i -v "$restored:/home/lutvzn" "$image" tar -C /home/lutvzn -xf - < "$tmp/home.tar"
run -v "$restored:/home/lutvzn:ro" "$image" sh -eu -c '
    test "$(cat "$HOME/.lucoa-smoke")" = home-persist
    test "$(stat -c %u:%a "$HERMES_HOME")" = 5997:700
    test -f "$HERMES_HOME/.env" || test -d "$HERMES_HOME/skills"
'
# Optional real transcription: LUCOA_TEST_STT_MODEL_DIR is a directory holding a
# copy of the downloaded model and its .sha256 (from ~/.hermes/cache/parakeet;
# use a copy readable by all, since the mount relabels it), LUCOA_TEST_STT_CLIP
# whisper.cpp's samples/jfk.wav from its source archive.
if [ -n "${LUCOA_TEST_STT_MODEL_DIR:-}" ] && [ -n "${LUCOA_TEST_STT_CLIP:-}" ]; then
    run --network=none -e LUCOA_STT_MODEL_DIR=/models -v "$LUCOA_TEST_STT_MODEL_DIR:/models:ro,Z" \
        -v "$LUCOA_TEST_STT_CLIP:/clip:ro,Z" "$image" sh -eu -c 'lucoa-stt /clip' >"$tmp/stt.txt"
    grep -qi "ask not what your country can do for you" "$tmp/stt.txt"
    echo 'PASS: lucoa-stt transcribed the sample clip'
fi

echo 'PASS: non-root tools, official-style Hermes build (pinned commit, sealed root-owned /opt/hermes, no .git, Debian trixie), no browser, rtk Hermes plugin seeding and rewrite, capmonster plugin (offline: seeding, load, key withheld from terminal commands), PhoneDriver (skill seeding, MCP over stdio, adb on loopback), bw (offline, data in the home, detected by the Hermes vault), gh and tea, parakeet-cli and lucoa-stt (offline), ip/ss/dig/sqlite3/rsync/pdftotext offline, no gnupg agents or file capabilities, dashboard sign-in (generated, private, persisted, refuses anonymous and wrong credentials), gateway, removed components (SSH, Pi, donsetch) absent, root refusal, hardened runtime, readiness, persistent mounts, graceful shutdown, exit 1 on a service exit, backup/restore'
echo 'NOT TESTED: real provider credentials, a model turn, messaging platforms, LAN firewall rules, long soak, arm64'
