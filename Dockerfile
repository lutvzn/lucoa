# syntax=docker/dockerfile:1
# Digest-pinned debian:trixie-slim (Debian 13, glibc), reviewed 2026-11-24.
# Hermes Agent is built the way its official image builds it (upstream
# Dockerfile at the pinned commit): source without .git, a sealed Python
# environment, the terminal UI and dashboard built in a throwaway stage with
# only their output kept, and the tool store from Hermes's pinned lock. Not
# taken from it: s6-overlay and its root start, Chromium, tmux, docker-cli and
# the compilers. lucoa runs Hermes as lutvzn from the first process.
FROM docker.io/library/debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS runtime-base

# Optional extra Debian packages (space-separated), e.g. "gcc make".
# They must work unprivileged; setuid bits are stripped below regardless.
ARG EXTRA_APT_PACKAGES=""

# Root is used only for image construction. No privilege-escalation packages.
# No SSH or other login server: the Hermes dashboard is the only way in.
# openssh-client stays so git and Hermes can reach remotes over SSH. adb is for
# PhoneDriver: the phonedriver daemon starts its server on 127.0.0.1:5037 inside
# the container when it first needs one. iproute2 (ip, ss), bind9-dnsutils (dig)
# and rsync are for troubleshooting and copying; sqlite3 for local databases;
# poppler-utils for pdftotext. gpg is listed so poppler's libgpgme takes it
# rather than the gnupg suite (gpg-agent, dirmngr, gpgsm, pinentry). No rsync
# daemon runs. python3 and rg on PATH are Hermes's own (see the final stage).
# Remove su and strip every setuid/setgid bit from the base image.
# hadolint ignore=SC2086
RUN case "$EXTRA_APT_PACKAGES" in *[!a-z0-9.+_:\ -]*) echo 'invalid EXTRA_APT_PACKAGES' >&2; exit 1 ;; esac \
    && apt-get -o Acquire::Retries=3 update \
    && DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
        ca-certificates curl git unzip xz-utils \
        openssh-client libatomic1 jq less procps adb \
        iproute2 bind9-dnsutils rsync sqlite3 poppler-utils gpg \
        $EXTRA_APT_PACKAGES \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /var/log/apt /var/log/dpkg.log \
    && rm -f /bin/su /usr/bin/su \
    && find / -xdev -type f -perm /6000 -exec chmod a-s {} + \
    && groupadd --gid 5997 lutvzn \
    && useradd --uid 5997 --gid 5997 --create-home --home-dir /home/lutvzn --shell /bin/bash lutvzn \
    && mkdir -p /opt/lucoa/bin /workspace \
    && chown -R lutvzn:lutvzn /opt/lucoa /workspace /home/lutvzn

ENV HOME=/home/lutvzn \
    PATH=/opt/lucoa/bin:/home/lutvzn/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# ---------- lucoa's own tools (uv, rtk, PhoneDriver, gh, tea, rtk's plugin, PhoneDriver's skill) ----------
FROM runtime-base AS lucoa-tools
COPY --chown=lutvzn:lutvzn build/versions.env build/install-uv.sh build/install-rtk.sh \
    build/install-phonedriver.sh build/install-gh.sh build/install-tea.sh /tmp/lucoa-build/
USER lutvzn
RUN sh /tmp/lucoa-build/install-uv.sh && sh /tmp/lucoa-build/install-rtk.sh \
    && sh /tmp/lucoa-build/install-phonedriver.sh \
    && sh /tmp/lucoa-build/install-gh.sh && sh /tmp/lucoa-build/install-tea.sh

# ---------- whisper.cpp's parakeet-cli, for lucoa-stt (see the script) ----------
# cmake and the compilers stay in this stage; only the binary and licenses go on.
FROM runtime-base AS parakeet
RUN apt-get -o Acquire::Retries=3 update \
    && DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 install -y --no-install-recommends cmake g++ make \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb
COPY --chown=lutvzn:lutvzn build/versions.env build/install-parakeet.sh /tmp/lucoa-build/
USER lutvzn
RUN sh /tmp/lucoa-build/install-parakeet.sh

# Debian's python3 bootstraps Hermes's pm in the build stages only.
FROM runtime-base AS build-base
RUN apt-get -o Acquire::Retries=3 update \
    && DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=3 install -y --no-install-recommends python3 \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb

# ---------- Hermes source at the pinned commit (see the script) ----------
FROM build-base AS hermes-source
COPY build/versions.env build/fetch-hermes.sh /tmp/lucoa-build/
RUN sh /tmp/lucoa-build/fetch-hermes.sh

# ---------- Hermes's pinned toolchain (pm/lock.json, SHA-256 checked) ----------
# Python 3.14, uv, Node.js with npm, FFmpeg and ripgrep go to the tool store in
# /opt/hermes/tools; pm's own worker environment to /opt/hermes/pm-runtime.
# Hermes's Chromium is not installed.
FROM build-base AS hermes-base
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    HERMES_RUNTIME_DIR=/opt/hermes/tools
WORKDIR /opt/hermes
COPY --from=hermes-source /opt/hermes/pm/ pm/
COPY --from=hermes-source /opt/hermes/hermes_constants.py ./
COPY --from=hermes-source /opt/hermes/hermes_cli/__init__.py /opt/hermes/hermes_cli/runtime_state.py hermes_cli/
COPY --from=hermes-source /opt/hermes/scripts/bundles/payload.py scripts/bundles/
# The build stages use Hermes's Python, Node and npm by these names; the
# runtime image does not keep the links.
RUN python3 -c 'from pm import ensure; [ensure(name, explicit=True) for name in ("uv", "npm", "ffmpeg", "ripgrep")]' \
    && python3 -c 'from pathlib import Path; from pm import installed_package; [Path("/usr/local/bin", command).symlink_to(installed_package(package).binary) for command, package in (("python3", "python"), ("node", "node"), ("npm", "npm"))]' \
    && python3 -c 'from pathlib import Path; from pm import stage_manager_runtime; from scripts.bundles.payload import seal_pm_runtime; root = Path("/opt/hermes"); python = Path("/usr/local/bin/python3").resolve(); stage_manager_runtime(python=python, destination=root / "pm-runtime", project=root / "pm"); seal_pm_runtime(root, python)' \
    && node --version && npm --version
ENV HERMES_PYTHON=/usr/local/bin/python3

# ---------- Sealed Python environment (/opt/hermes/.venv) ----------
# Extras: [all] (cron, pty, MCP, ACP, web, Google, ...), [messaging] (Telegram,
# Discord, Slack for the gateway), [anthropic], and [documents] (the office and
# PDF skills). The venv is sealed; other extras install on first use into
# $HERMES_HOME/installs. --record-selection records this set as the baseline.
FROM hermes-base AS python-deps
COPY --from=hermes-source /opt/hermes/pyproject.toml /opt/hermes/setup.py /opt/hermes/uv.lock ./
RUN touch README.md \
    && python3 -m pm.build_env --source /opt/hermes --python /usr/local/bin/python3 \
        --cache /tmp/uv-cache --out /opt/hermes/.venv --no-install-project --sealed --record-selection \
        --extra all --extra messaging --extra anthropic --extra documents \
    && rm -rf /tmp/uv-cache README.md

FROM python-deps AS icons
COPY --from=hermes-source /opt/hermes/scripts/generate_icons.py scripts/
COPY --from=hermes-source /opt/hermes/assets/ assets/
RUN /opt/hermes/.venv/bin/python -I scripts/generate_icons.py --source /opt/hermes --out /tmp/hermes-icons

# ---------- Terminal UI and dashboard (dependencies stay in this stage) ----------
FROM hermes-base AS frontend
RUN python3 -c 'from pathlib import Path; from pm import ensure, installed_package; ensure("pnpm", explicit=True); Path("/usr/local/bin/pnpm").symlink_to(installed_package("pnpm").binary)' \
    && pnpm --version
COPY --from=hermes-source /opt/hermes/package.json /opt/hermes/pnpm-lock.yaml /opt/hermes/pnpm-workspace.yaml /opt/hermes/.npmrc ./
COPY --from=hermes-source /opt/hermes/web/package.json web/
COPY --from=hermes-source /opt/hermes/ui-tui/package.json ui-tui/
COPY --from=hermes-source /opt/hermes/ui-tui/packages/hermes-ink/ ui-tui/packages/hermes-ink/
COPY --from=hermes-source /opt/hermes/apps/shared/ apps/shared/
COPY --from=hermes-source /opt/hermes/scripts/build/ scripts/build/
# The root node_modules/typescript links into pnpm's store, which never reaches
# the runtime image: keep a dereferenced copy (Hermes lints TypeScript with it).
RUN node scripts/build/node-deps.mjs --source /opt/hermes --workspace ui-tui --workspace web \
    && mkdir -p /opt/products \
    && cp -RL node_modules/typescript /opt/products/typescript
COPY --from=hermes-source /opt/hermes/web/ web/
COPY --from=hermes-source /opt/hermes/ui-tui/ ui-tui/
COPY --from=hermes-source /opt/hermes/scripts/generate-icons.mjs /opt/hermes/scripts/generate_icons.py scripts/
COPY --from=hermes-source /opt/hermes/assets/ assets/
COPY --from=icons /tmp/hermes-icons /tmp/hermes-icons
RUN node scripts/build/tui.mjs --source /opt/hermes --out /opt/products/tui \
    && node scripts/build/web.mjs --source /opt/hermes --icons /tmp/hermes-icons --out /opt/products/web

# ---------- Bitwarden CLI (npm package, on Hermes's Node; see the script) ----------
FROM hermes-base AS bw
COPY build/versions.env build/install-bw.sh /tmp/lucoa-build/
COPY build/bw/package.json build/bw/package-lock.json /tmp/lucoa-build/bw/
RUN sh /tmp/lucoa-build/install-bw.sh

# ---------- Assembled Hermes install (/opt/hermes) ----------
FROM python-deps AS hermes
COPY --from=frontend /opt/products/typescript /opt/hermes/node_modules/typescript
RUN mkdir -p /opt/hermes/node_modules/.bin \
    && ln -s ../typescript/bin/tsc /opt/hermes/node_modules/.bin/tsc
COPY --from=frontend /opt/products/tui /opt/hermes/ui-tui
COPY --from=frontend /opt/products/web /opt/hermes/hermes_cli/web_dist
COPY --from=hermes-source /opt/hermes/ /opt/hermes/
COPY build/hermes-sitecustomize.py /tmp/lucoa-sitecustomize.py
# Hermes's assembler binds the environment, tool store and built UIs to this
# tree. The image owns the install: `hermes update` points to a new image.
# hermes-sitecustomize.py keeps Hermes's file copies (its bundled skills) from
# carrying the container's SELinux label into the home volume. pm's facts are
# shared, non-secret metadata; uv's build-time locks go.
RUN /opt/hermes/.venv/bin/python -m docker.build_agent \
    && printf 'docker\n' >/opt/hermes/.install_method \
    && stamp=/opt/hermes/install-stamp.json \
    && jq -e '.schemaVersion == 2 and .commit != null' "$stamp" >/dev/null \
    && jq '.pmRuntime = "/opt/hermes/pm-runtime"' "$stamp" >/tmp/stamp.json && mv /tmp/stamp.json "$stamp" \
    && site=$(/opt/hermes/.venv/bin/python -I -c 'import sysconfig; print(sysconfig.get_path("purelib"))') \
    && test -d "$site" && test ! -e "$site/sitecustomize.py" \
    && install -m 644 /tmp/lucoa-sitecustomize.py "$site/sitecustomize.py" \
    && mkdir -p /etc/hermes \
    && python3 -c 'import json, pathlib, tomllib; stamp = json.loads(pathlib.Path("install-stamp.json").read_text()); version, commit = stamp["baseVersion"], stamp["commit"]; pathlib.Path("/etc/hermes/image-provenance.json").write_text(json.dumps({"schema": 1, "deployment_kind": "image", "manager": "docker", "image": "lucoa", "version": version, "revision": commit}, sort_keys=True, separators=(",", ":")) + "\n")' \
    && chmod 0444 /etc/hermes/image-provenance.json \
    && mkdir -p /opt/hermes-links \
    && python3 -c 'import shutil; from pathlib import Path; from pm import env_for, installed_package; links = {command: installed_package(package).binary for command, package in (("python3", "python"), ("node", "node"), ("npm", "npm"), ("ffmpeg", "ffmpeg"), ("rg", "ripgrep"))}; links["ffprobe"] = links["ffmpeg"].with_name("ffprobe"); links["npx"] = Path(shutil.which("npx", path=env_for("npm", base_env={})["PATH"])); [Path("/opt/hermes-links", command).symlink_to(target) for command, target in links.items()]' \
    && ln -s /opt/hermes/.venv/bin/hermes /opt/hermes-links/hermes \
    && chmod 0644 /opt/hermes/tools/facts.json \
    && rm -f /opt/hermes/.venv/.lock /opt/hermes/pm-runtime/.lock /tmp/lucoa-sitecustomize.py \
    && find /opt/hermes -name __pycache__ -prune -exec rm -rf {} + \
    && chmod -R a+rX,go-w /opt/hermes

FROM runtime-base AS final
# Root owns /opt/hermes and lutvzn cannot write it, as in the official image.
COPY --from=hermes /opt/hermes /opt/hermes
COPY --from=lucoa-tools --chown=lutvzn:lutvzn /opt/lucoa /opt/lucoa
COPY --from=bw --chown=lutvzn:lutvzn /opt/lucoa /opt/lucoa
COPY --from=parakeet --chown=lutvzn:lutvzn /opt/lucoa /opt/lucoa
COPY --chown=lutvzn:lutvzn scripts/lucoa-stt.sh /opt/lucoa/bin/lucoa-stt
# lucoa's CapMonster captcha plugin; seed-plugins.sh places it, off until enabled.
COPY --chown=lutvzn:lutvzn plugins/capmonster/ /opt/lucoa/plugins/capmonster/
COPY --chown=lutvzn:lutvzn build/versions.env /opt/lucoa/versions.env
COPY scripts/entrypoint.sh scripts/supervise.sh scripts/healthcheck.sh scripts/dashboard-auth.sh \
    scripts/seed-plugins.sh /usr/local/lib/lucoa/
COPY --from=hermes /etc/hermes /etc/hermes
# hermes on PATH, plus Hermes's Python 3.14, Node.js, npm, FFmpeg and ripgrep,
# as the official image links them. The sealed venv's interpreter is
# /usr/local/bin/python3.
COPY --from=hermes /opt/hermes-links/ /usr/local/bin/
# /opt/data is the official image's Hermes home. Data moved from it keeps
# /opt/data paths (hook commands, scripts, skills, memories); the link sends
# them to this image's Hermes home.
RUN chmod 755 /usr/local/lib/lucoa/*.sh /opt/lucoa/bin/lucoa-stt \
    && for tool in hermes python3 node npm npx ffmpeg ffprobe rg; do test -x "/usr/local/bin/$tool"; done \
    && test ! -e /usr/bin/python3 \
    && ln -s /home/lutvzn/.hermes /opt/data

# HERMES_HOME (sign-ins, config, sessions, memories, skills, cron, extras
# installed on use) is on the home volume; the Hermes install stays in
# /opt/hermes. HERMES_TUI_DIR/HERMES_WEB_DIST name the UIs built in the image.
# MALLOC_ARENA_MAX=2 caps glibc's per-thread malloc arenas: the gateway runs
# about 40 threads, and fewer arenas leave less freed memory stranded in RSS.
# gh: no telemetry, and no update notice (the image owns the install).
ENV XDG_CONFIG_HOME=/home/lutvzn/.config \
    XDG_STATE_HOME=/home/lutvzn/.local/state \
    XDG_CACHE_HOME=/home/lutvzn/.cache \
    XDG_RUNTIME_DIR=/tmp/lucoa-runtime \
    SHELL=/bin/bash \
    TERM=xterm-256color \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    HERMES_HOME=/home/lutvzn/.hermes \
    HERMES_RUNTIME_DIR=/opt/hermes/tools \
    HERMES_PYTHON=/opt/hermes/.venv/bin/python \
    HERMES_TUI_DIR=/opt/hermes/ui-tui \
    HERMES_WEB_DIST=/opt/hermes/hermes_cli/web_dist \
    MALLOC_ARENA_MAX=2 \
    GH_TELEMETRY=0 \
    GH_NO_UPDATE_NOTIFIER=1

WORKDIR /workspace
USER lutvzn
EXPOSE 8787
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 \
    CMD ["/usr/local/lib/lucoa/healthcheck.sh"]
ENTRYPOINT ["/usr/local/lib/lucoa/entrypoint.sh"]
# Default workload: the Hermes dashboard (8787) and gateway, run by
# supervise.sh (see entrypoint.sh). The engine owns restarts.
CMD ["serve"]
