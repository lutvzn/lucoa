## Project overview

**lucoa** is a personal, always-on container for **Hermes Agent** (NousResearch/hermes-agent, MIT). It bundles:

- Hermes Agent in `/opt/hermes`, built the way its official image is built, with its own pinned toolchain (Python 3.14, Node.js, ripgrep, FFmpeg, uv)
- Tools for Hermes's commands: git, ssh client, ripgrep, jq, Python 3, uv, rtk (with rtk's Hermes plugin, `rtk-rewrite`)
- PhoneDriver (hridaya423/phonedriver, AGPL-3.0) and Debian's `adb`, so Hermes can operate an Android phone through PhoneDriver's stdio MCP server (added at the user's request on 2026-11-26)
- The Bitwarden CLI, `bw` (bitwarden/clients, open-source build, GPL-3.0; added at the user's request on 2026-11-26)

**The Hermes dashboard is the only way in** (plus any messaging platforms the owner connects to the gateway). On 2026-11-24 the user tested Pi Pocket, found it did not suit their use case, and asked to remove everything related to pi and make Hermes the main agent. They chose the dashboard plus gateway workload and asked to keep rtk and drop donsetch. Removed: Pi Pocket, pi, pi-durable, the Pi Pocket RTK drop-in, `seed-plugins.mjs`, donsetch, fnm/Node, and the Pi tests and docs. Do not reintroduce them without the user's agreement.

Earlier the same day the user asked to remove direct SSH access: Dropbear, SFTP, Claude Code, the `pi` command and the pi plugins. Do not reintroduce SSH, another login or terminal service, or another browser UI without the user's agreement. Hermes's OpenAI-compatible API server stays off.

On 2026-11-24 the user also asked to build Hermes the way the official image does, to drop Chromium, and to move to Debian trixie-slim. The image has no browser, so Hermes's browser tools are unavailable unless the owner connects a remote one. Do not add Chromium or another browser back without the user's agreement.

Ovis, herdr-core, Bun, and podman-remote were removed at the user's request on 2026-11-24. Do not reintroduce them or another session-persistence layer (such as tmux) without the user's agreement.

The image must use a digest-pinned **`debian:trixie-slim`** (Debian 13, glibc) base, switched from `fedora:45` at the user's request on 2026-11-24 (earlier: `node:26-trixie-slim` to `fedora:45` on 2026-11-13, and away from `node:26-alpine` on 2026-11-04). Its default workload is the **Hermes dashboard** on port 8787 plus the **Hermes gateway** (cron and messaging, no inbound port), in the foreground under `scripts/supervise.sh` as a non-root user. An interactive shell is an optional command override (or `podman exec` from the host), not the default workload.

## Container requirements

- Keep the image minimal and compatible with Debian and glibc. Install OS packages with `apt-get install -y --no-install-recommends` and remove the apt lists and caches in the same layer. Hermes's toolchain comes from its own `pm/lock.json` (SHA-256 checked) and its dependencies from `uv.lock` and `pnpm-lock.yaml`; build tools such as pnpm stay in throwaway stages.
- Include Hermes Agent and make `hermes` and the tools available on `PATH` to Hermes's commands and command overrides.
- Run the Hermes dashboard and gateway in the foreground (`CMD ["serve"]` via `scripts/entrypoint.sh` and `scripts/supervise.sh`) as the non-root `lutvzn` user (UID/GID 5997); the container exits 0 on SIGTERM and 1 if either exits by itself. Leave container restart policy to the container engine.
- Persist the Hermes home (`~/.hermes`: config, provider keys, sessions, memories, skills, cron), lucoa's state (`~/.local/state/lucoa`), and workspaces in user-writable mounts. Persistent files do not preserve live processes across container restarts; a Hermes turn in progress ends.
- Never expose an unauthenticated service. The dashboard requires its username/password sign-in (lucoa generates one on first start unless the owner set their own); never pass `--insecure`, enable the API server unauthenticated, or bake a password, hash, or signing secret into the image.
- The deployment host's LAN IP is **`10.0.0.50`**. New deployment examples default to **`0.0.0.0:8787:8787`**; users choose narrower bindings in run commands, Compose, or Quadlet and enforce source restrictions with host/network ingress rules. Do not configure firewall rules inside the container. This default does not authorize changing the live deployment's bindings or private `.env`.
- **Prefer rootless solutions** (relaxed from a strict no-root rule at the user's request on 2026-11-06). The default workload still runs as the dedicated unprivileged `lutvzn` user, and the final image keeps an explicit non-root `USER`. Choose tools, packages, and designs that work unprivileged whenever a rootless option exists.
- Root inside the container is no longer forbidden outright. Use it only when a task has no reasonable rootless alternative, keep it opt-in rather than the default workload, and document why. Never require privileged container mode, root-owned services, or added capabilities for normal operation.
- Install agent packages and their writable state in locations accessible to the non-root user. Do not rely on root's home directory or root-only package locations.
- Avoid privilege-escalation utilities (`sudo`, `doas`, setuid helpers) by default. Adding one needs a documented reason and the user's agreement.
- Prefer limiting root during image construction to build-time setup.
- Ensure the runtime user's home, workspace, caches, and configuration directories are writable by that user.
- Never bake credentials, API keys, tokens, or private configuration into image layers. Supply secrets at runtime.

## Naming

The project is **lucoa**. Source, images, the Compose service, paths, and test settings
use `lucoa` / `LUCOA`. Do not rotate credentials or change a live port binding without approval.

## Current state (2026-11-24)

- Base: digest-pinned `debian:trixie-slim`, glibc, amd64 builds only.
- Runtime user: `lutvzn` (UID/GID 5997), home `/home/lutvzn`. No other account.
- Agent: Hermes Agent 0.23.4, commit `8fc0374…` (`build/versions.env`: version and commit). The Dockerfile follows upstream's Dockerfile at that commit (see `docs/build-and-ci.md#hermes-build`):
  - `build/fetch-hermes.sh` fetches the commit, checks the tag, writes `install-stamp.json` with Hermes's `write_install_stamp.py`, then deletes `.git` and what upstream's `.dockerignore` excludes;
  - `pm` installs uv, Node/npm, FFmpeg and ripgrep into `/opt/hermes/tools` (no Chromium);
  - `pm.build_env --sealed` builds `/opt/hermes/.venv` with extras `all`, `messaging`, `anthropic`, `documents`;
  - the TUI and dashboard are built in a throwaway stage;
  - `docker.build_agent` assembles the tree; `.install_method` = `docker` and `/etc/hermes/image-provenance.json` (image `lucoa`) make `hermes update` refuse.
  - Skipped from upstream: s6-overlay and its root start, Chromium, the SQLite rebuild, the desktop Webapp, the Photon iMessage sidecar, tmux, docker-cli, compilers.
- `/opt/hermes` is root-owned and not writable by lutvzn. `HERMES_RUNTIME_DIR=/opt/hermes/tools`; `/usr/local/bin/{hermes,python3,node,npm,npx,ffmpeg,ffprobe,rg}` link into it, as upstream does (the sealed venv's interpreter is `/usr/local/bin/python3`). Debian's python3 is only in the build stages. `MALLOC_ARENA_MAX=2` is set image-wide (user's request 2026-11-25; about 4% less RSS per Hermes process in an empty-home test). uv 0.13.9 and rtk 1.2.1 are pinned by checksum in `/opt/lucoa`.
- `build/hermes-sitecustomize.py` (in the venv's site-packages) makes `shutil` skip the `security.selinux` xattr. Otherwise the bundled skills Hermes copies into `~/.hermes/skills` keep the first container's private MCS label, and the next container on SELinux hosts cannot read them.
- `HERMES_HOME=/home/lutvzn/.hermes` holds only user data and extras Hermes installs on first use (Matrix's `matrix` extra is one: it lands in `~/.hermes/installs/` and needs one restart). `/opt/data` (the official image's Hermes home) is a root-owned link to it, so data moved from the official image keeps its `/opt/data` paths.
- Default workload: `supervise.sh` runs `hermes dashboard --host 0.0.0.0 --port 8787 --no-open` and `hermes gateway run` from `/workspace`. The gateway's only listener is a shutdown-watchdog socket on 127.0.0.1. The health check requires port 8787. `/api/status` is public by Hermes's design. No SSH server, SFTP, Claude Code, pi or Pi Pocket is in the image; leftover `LUCOA_SSH_*` settings are ignored with a warning.
- Dashboard sign-in (`scripts/dashboard-auth.sh`): the owner's own sign-in wins (`HERMES_DASHBOARD_BASIC_AUTH_PASSWORD`/`_PASSWORD_HASH`, OAuth or session token in the environment or `~/.hermes/.env`, or a password/hash under `dashboard.basic_auth` in `config.yaml`). Otherwise lucoa generates user `lutvzn` and a random password into `~/.local/state/lucoa/dashboard-password`, and the scrypt hash (made by `hermes dashboard password` in a scratch home) plus a signing secret into `dashboard-auth.env` (both 0600). `supervise.sh` passes those to the dashboard process only. They stay out of `config.yaml` because the signed-in dashboard returns `config.yaml` at `/api/config`. The log names the file, never the password; tests never print it.
- rtk plugin: `scripts/seed-plugins.sh` copies rtk's Hermes plugin (`rtk init --agent hermes`, a `pre_tool_call` hook rewriting `terminal` commands) from `/opt/lucoa/plugins/rtk-rewrite` into `~/.hermes/plugins/`, leaving an edited or deleted copy alone. It stays off until the owner runs `hermes plugins enable rtk-rewrite`.
- PhoneDriver 0.1.7 (`build/install-phonedriver.sh`, checksum pinned in `build/versions.env`; pinned inside the 14-day age rule because it is a security release) is in `/opt/lucoa/bin`, with Debian's `adb` (34.0.5). `phonedriver mcp` starts PhoneDriver's daemon (socket `$XDG_RUNTIME_DIR/phonedriver/daemon.sock`) and adb's server on 127.0.0.1:5037 on demand. Android 8.0 or later only (its helper is dexed with `--min-api 26`); no iPhone from Linux. `seed-plugins.sh` also places `phonedriver skill` as the Hermes skill `~/.hermes/skills/phonedriver` (same edit/delete rules as the rtk plugin). The MCP server is opt-in: `hermes mcp add phonedriver --command phonedriver --args mcp` (it prompts; a cold first connect can time out and save it disabled). USB needs `/dev/bus/usb` bind-mounted, SELinux labels off, and the host udev rule `../lucoa-host/udev/70-lucoa-adb.rules` (root on the host, the only root step; group `lutvzn`, mode 0660 for devices with an adb interface). Hermes's elicitation carries PhoneDriver's payment guard to the owner.
- Bitwarden CLI 2026.10.1 is the npm package `@bitwarden/cli` on Hermes's Node.js (switched from the 143 MB release binary, which bundles Node 22, at the user's request on 2026-11-26). `build/bw/package.json` pins it, `build/bw/package-lock.json` pins every dependency's integrity hash, and the throwaway `bw` stage (FROM `hermes-base`, so Hermes's node and npm) runs `build/install-bw.sh`: `npm ci --ignore-scripts` into `/opt/lucoa/lib/bw` (69 MB, `*.map` deleted), `/opt/lucoa/bin/bw` a link to `bw.js` (`#!/usr/bin/env node`). `BW_VERSION` (checked against package.json) and the tag's `LICENSE_GPL.txt` are pinned in `build/versions.env`. `ci/bump-versions.mjs` uses npm's publish times and regenerates the lockfile with `--before=<cutoff>`. Not `bw-bit-*` (Bitwarden-licensed Secrets Manager); 2026.11.x was inside the 14-day age rule. `npm audit` reports 4 high and 2 low advisories in its dependencies (multer via `bw serve`, node-forge, tmp via inquirer); 2026.11.1 has the same six; the scan fails only on CRITICAL. bw's data is `~/.config/Bitwarden CLI/data.json` in the home. No `bw --version` at build time: every bw command first fetches its server's config. Hermes's vault (`vault.bitwarden`, on by default) finds it on `PATH`: `hermes vault sources` reports Bitwarden detected; it unlocks only from an interactive chat. `bws` (Secrets Manager CLI) is not installed. Not signed in to any server on the live deployment; the host's Vaultwarden (`https://vault.lct.st`, also `http://vaultwarden` on the shared network) answers from a container on `systemd-traefik`.
- Image size is about 1.8 GB (was 3.9 GB on Fedora with Chromium): `/opt/hermes` 1.5 GB (tool store 1.0 GB, of which FFmpeg 438 MB, Python 250 MB, Node 226 MB; venv 359 MB), Debian `/usr` 186 MB, `/opt/lucoa` 53 MB.
- Shell and Python tests: `scripts/`, `tests/smoke.sh`, `tests/soak.sh`, `tests/python.py`, `tests/dashboard.py`. `ci/bump-versions.mjs` tracks uv, rtk, Hermes (semver tags only; Hermes also has calendar tags), the base image, CI tools and actions.
- Host-side admin (builder account, Quadlet CLI) is in the sibling repository `../lucoa-host`.
- Docs: `README.md` (setup), `docs/` (Hermes, Python, operations, build/CI, testing).
- Live deployment: migrated with the user's approval on 2026-11-24. The Quadlet at
  `~/.config/containers/systemd/lucoa/lucoa.container` runs the local build `localhost/lucoa:live` (no `AutoUpdate`;
  GHCR has no Hermes image yet). Traefik routes `https://lucoa.lct.st` to port 8787; host ports are
  `9561`→8787 and `10000-10019`. Its `.env` holds only `HERMES_DASHBOARD_PUBLIC_URL=https://lucoa.lct.st`. It is on `traefik.network`, shared with
  nearly every container on the host, so it reaches them by name. The user declined joining `spiderwarden.network`
  (2026-11-24; they plan to remove SpiderWarden): do not add it. bitmagnet/gluetun (pasta) is reached at
  `host.containers.internal:9431-9432`. Pre-migration unit, `.env` and home archive are in
  `~/.local/share/containers/lucoa/pre-pocket-20261124/`. Quadlet scans `~/.config/containers/systemd`
  recursively: never leave a copy of a `.container` file anywhere under it. Do not rotate credentials or
  change bindings without approval.
- Moved to the Hermes image at the user's request on 2026-11-24: `localhost/lucoa:live` is the Debian Hermes build, the `9562`→2222 publish and the `LUCOA_SSH_*`/`PI_POCKET_*` lines are gone. Rollback image `localhost/lucoa:live-ssh-20261124`; the previous unit, `.env` and a home archive are in `~/.local/share/containers/lucoa/pre-hermes-20261124/`. The old home's pi, Pi Pocket, Claude and SSH files were left in place. Verified: healthy, both Hermes processes stay up, `https://lucoa.lct.st` serves the sign-in and refuses anonymous API requests, the generated password signs in. Rebuild with `sh ci/build.sh localhost/lucoa:live`, then `systemctl --user restart lucoa`.
- Replaced the official-image `hermes` Quadlet at the user's request on 2026-11-24 (one container: lucoa). Its unit and `.env` were moved out of the Quadlet tree to `~/.local/share/containers/lucoa/pre-merge-20261124/hermes-unit/`; its data dir `~/.local/share/containers/hermes` (Hermes 0.23.3) was copied, not moved, into lucoa's `~/.hermes` (without `.cache`, `tmp`, `home/`, sockets and locks; the old `home/`'s `.config`, `.local`, `.cua-driver` went into lucoa's home). The old `installs/` venv was set aside to `pre-merge-20261124/old-image-installs-*` (it made Hermes report the venv out of sync); Hermes reinstalled the `matrix` extra. The Codex login from the user's test session that evening (test home kept at `pre-merge-20261124/hermes-lucoa-test`) replaced the old one, which had been failing to refresh since 2026-11-23. The user chose to drop the API server: `API_SERVER_*` are commented out in `~/.hermes/.env`, `9151` is no longer published, and `https://hermes.lct.st` redirects to `https://lucoa.lct.st` (Traefik labels on the lucoa unit; the name has no DNS record on the host's resolver). The unit gained `Wants/After=lightpanda.service` and the old read-only mounts `/home/lutvzn/Projects` and `/home/lutvzn/.config/containers/systemd`. The backup plan (`backup/capture-plan.json`, `services.tsv`) now captures `lucoa.service` offline instead of `hermes`. Verified: healthy; Matrix logged in, E2EE with cross-signing, 12 rooms; email IMAP/SMTP pass; Hindsight provider active, `hindsight:8888` healthy with the `hermes` bank; camofox and searxng reachable; the `/opt/data` rtk hook registers; `hermes auth list` shows the Codex login; backup tests and `capture_all.py --dry-run` pass. Rollback: stop lucoa, move `hermes-unit/hermes.container` and `.env` back to `~/.config/containers/systemd/hermes/`, daemon-reload, start `hermes.service`.
- PhoneDriver on the live deployment (2026-11-26, user's request, Android on USB to the server): the Quadlet gained `Volume=/dev/bus/usb:/dev/bus/usb`; `mcp_servers.phonedriver` (`phonedriver mcp`, all 18 tools, enabled) is in `~/.hermes/config.yaml`; the gateway runs it. Rollback image `localhost/lucoa:live-pre-phonedriver-20261126`; the previous unit and `config.yaml` are in `~/.local/share/containers/lucoa/pre-phonedriver-20261126/`. The phone on the server's USB is a motorola edge 30 neo, Android 14 (API 34), serial 0084372232: USB ID 22b8:2e82 in file transfer only (lsusb's database mislabels it as a Moto G), 22b8:2e76 with USB debugging (the adb interface the udev rule matches). The host udev rule is installed in `/etc/udev/rules.d/` (2026-11-26). Verified that day: adb in lucoa lists the phone as authorized (key `~/.android/adbkey` in lucoa's home), `phonedriver doctor --device` passes (helper deployed, UI tree and video), `phonedriver snapshot` reads the screen. `~/.hermes/config.yaml` is mode 640, carried over from the official image's data (lucoa creates 600); left as is.
- Not verified: a real provider and model turn (Codex refresh, Hindsight recall and retain, Matrix and email replies), the rtk hook and plugin in a live turn, cron jobs firing under lucoa, the camofox and homeassistant plugin tools, the dashboard behind Traefik or from other LAN devices, the interactive TUI past its first-run setup prompt, arm64, hosted CI, Quadlet boot, the dotfiles bootstrap, long soak runs.
- Full dated handoff history: `docs/history/AGENTS-handoff-2026-11.md` and `docs/history/PLAN-2026-11.md`.

## Development guidelines

- Keep changes focused on building, configuring, and documenting this container image.
- Use installation methods supported by each tool; verify package names and sources rather than guessing them.
- Prefer pinned tool versions and reproducible installation steps.
- Avoid unnecessary dependencies, background services, and build artifacts in the final image.
- Document build and run commands, configuration, and required runtime environment variables as they are introduced.

## Validation

When changing the image or installation scripts:

1. Build the image using the digest-pinned `debian:trixie-slim` base.
2. Confirm the default runtime user is not root (`id -u` must not return `0`).
3. Confirm Hermes starts as the default user, refuses to start as root, and that the dashboard refuses anonymous and wrong-credential requests without exposing the password, its hash, or the signing secret.
4. Confirm no SSH server, SFTP server, or other login service is present or listening.
5. Confirm configuration, cache, and workspace writes work without root privileges.
6. Confirm normal operation does not require privilege escalation or privileged container mode.
7. Verify shutdown, restart, and state persistence.

Report any checks that could not be run rather than claiming they passed.
