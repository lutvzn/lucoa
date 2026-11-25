# lucoa plan and status

## Goal

Build **lucoa**: a personal, always-on agent container based on a digest-pinned
**`debian:trixie-slim`**. It runs **Hermes Agent** in the foreground under an
unprivileged user: its web dashboard (port 8787, username/password sign-in) and
its gateway (cron and messaging). The dashboard is the only way in. There is no
SSH.

`AGENTS.md` defines the project requirements.

## Status (2026-11-24)

- Ovis, herdr-core, Bun, and podman-remote removed at the user's request. SSH was then
  the only workload; `scripts/services.sh`, `tests/http.sh`,
  `tests/podman-remote.sh`, and `docs/podman-remote.md` were deleted.
- Image builds on `fedora:45` with fnm-managed Node 26.13.1 and uv 0.13.9.
- All pins updated to latest on 2026-11-24 (Claude Code 2.1.331, pi 1.6.0).
- Pi Pocket 0.30.1 and pi-durable 1.6.0 added at the user's request, with
  Chromium. `scripts/supervise.sh` runs Dropbear and Pi Pocket; port 8787 is
  published in every example. Smoke (with a 15 s soak) and SSH suites pass on
  rootless Podman.
- pi plugins added at the user's request: pi-fff 0.11.0, pi-web-access 0.48.0,
  pi-blackhole 0.5.19, and RTK (rtk 1.2.1 plus its pi extension), offered to
  pi's settings at start by `scripts/seed-plugins.mjs`. Pi Pocket does not load
  pi packages, so only RTK has a Pi Pocket drop-in (`lucoa-rtk.ts`, off until
  the owner turns it on). `tests/plugins.mjs` covers rtk, the drop-in's wrap,
  seeding, and pi loading the packages over RPC.
- SSH and everything for pi over SSH removed at the user's request (2026-11-24):
  Dropbear, SFTP, SSH key provisioning, port 2222, Claude Code, the `pi`
  command, the standalone pi-durable/pi-ai/chord packages, the pi plugins and
  their seeding, `tests/ssh.sh`, `tests/durable.mjs`, `scripts/ssh-shell.sh`,
  `build/plugins/rtk.ts`, and `docs/ssh.md`. Kept: Pi Pocket, Chromium, rtk and
  the `lucoa-rtk.ts` drop-in, git, the ssh client, ripgrep, jq, Python/uv.
  Old `LUCOA_SSH_*` settings are ignored with a warning. The smoke suite passes
  on rootless Podman; the image is about 2.1 GB.
- Pi replaced by Hermes Agent at the user's request (2026-11-24): the user tested
  Pi Pocket and found it did not suit their use case. Removed Pi Pocket, pi,
  pi-durable, the `lucoa-rtk.ts` drop-in, `seed-plugins.mjs`, `tests/pocket.py`,
  `tests/plugins.mjs`, `build/agents/`, donsetch, and fnm/Node. Added Hermes
  Agent 0.23.4 via its installer at a pinned commit, a generated dashboard sign-in
  (`scripts/dashboard-auth.sh`), rtk's Hermes plugin (`scripts/seed-plugins.sh`),
  `tests/dashboard.py` and `docs/hermes.md`. The smoke suite (with a 15 s soak)
  passes on rootless Podman; the image is about 4.0 GB.
- Official-style Hermes build on Debian at the user's request (2026-11-24): the
  base moved from `fedora:45` to `debian:trixie-slim`, Chromium was dropped, and
  Hermes is built the way its official image is (source without `.git`, sealed
  venv, UIs built in a throwaway stage, root-owned `/opt/hermes`).
  `build/install-hermes.sh`, `scripts/hermes-chromium.sh` and the runtime links
  in the Hermes home were removed; `build/fetch-hermes.sh` was added.
  The smoke suite (with a 15 s soak) passes on rootless Podman; the image is
  about 1.8 GB (was 3.9 GB).
- Runtime `lutvzn` (5997); host admin lives in `../lucoa-host`.

## Open items

- Live deployment migrated on 2026-11-24 to `localhost/lucoa:live` (see
  AGENTS.md). Publish the image to GHCR and switch the Quadlet back to a
  registry image with `AutoUpdate` once this work is committed and tagged.
  `lucoa update` from `../lucoa-host` cannot pull a `localhost/` image.
- The `lucoa-builder` account and socket from `../lucoa-host` are no longer
  used by the container. Remove them with that repository's script if unwanted.
- The live deployment moved to the Hermes image on 2026-11-24 at the user's
  request (2222 publish and old settings removed; rollback image
  `localhost/lucoa:live-ssh-20261124`).
- lucoa replaced the official-image `hermes` Quadlet on 2026-11-24 (its data,
  settings, Hindsight memory, Matrix and email; API server dropped; backups
  switched to lucoa; see AGENTS.md). Next: a real turn over Matrix or the
  dashboard to check Codex, Hindsight and the rtk hook.
- Hermes warns "install out of sync (pnpm: not installed or outdated)" on every
  start, also with a fresh home: pnpm stays in the build stage. Cosmetic; decide
  whether to silence it.
- Hermes 0.23.4 was released on 2026-11-24, inside the bump script's 14-day
  minimum age; rtk 1.2.1 (2026-11-19) too. Both were pinned on request.
- Decide whether the optional Python/uv tooling stays.
- Run the dotfiles bootstrap in a container; it still assumes Homebrew or sudo for some steps.
- Not verified: a real provider and model turn, the rtk plugin in a live turn,
  extras Hermes installs on first use, messaging platforms, the dashboard behind Traefik or from other
  devices, arm64, hosted CI, Quadlet boot, long soak, LAN source filtering.

Full history: [docs/history/PLAN-2026-11.md](docs/history/PLAN-2026-11.md).
