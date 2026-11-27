# lucoa

A personal, always-on container for **[Hermes Agent](https://hermes-agent.nousresearch.com)**,
Nous Research's self-improving AI agent. lucoa packages it in a non-root
container with persistent storage for your projects, settings, memories, and
provider sign-ins. Hermes's web dashboard is the only way in: there is no SSH.

```text
Browser → Hermes dashboard (port 8787) → lucoa → Hermes Agent
                    Hermes gateway (cron, messaging) ↗
```

- **Base:** Debian 13 `trixie-slim` (glibc, digest pinned).
- **Runtime user:** `lutvzn`, UID/GID `5997:5997`; no sudo or privileged mode.
- **Default workload:** the Hermes dashboard (username/password sign-in) and
  the Hermes gateway (scheduled jobs and any messaging platforms you connect),
  run by a small supervisor.
- **Agent:** Hermes Agent at a pinned release, built the way its official
  image is (no `.git` or build dependencies), with its own Python, Node.js,
  ripgrep, and FFmpeg.
- **Also included, for Hermes to use:** git, ssh (client), ripgrep, jq,
  Python 3, uv, uvx, rsync, sqlite3, pdftotext, `ip`/`ss` and `dig` for network
  troubleshooting, the GitHub and Gitea CLIs (`gh`, `tea`;
  [forge CLIs](docs/hermes.md#github-and-gitea-clis)), and rtk, with rtk's Hermes plugin placed for you (off
  until you turn it on); PhoneDriver and adb, so Hermes can operate an Android
  phone once you add its MCP server ([phone control](docs/hermes.md#phone-control-phonedriver));
  the Bitwarden CLI, `bw` ([Bitwarden](docs/hermes.md#bitwarden-cli-bw));
  and local speech to text for voice messages, `lucoa-stt` with Parakeet
  ([speech to text](docs/hermes.md#speech-to-text-parakeet); off until you
  configure it, and its model downloads on first use); and a captcha solver
  plugin for a remote Camofox browser that uses your CapMonster Cloud account
  ([captcha solving](docs/hermes.md#captcha-solving-capmonster); off until you
  turn it on).
  There is no browser, so Hermes's browser tools are
  unavailable unless you connect a remote one. See
  [docs/hermes.md](docs/hermes.md).

## Contents

- [Setup](#setup)
- [Choose a deployment method](#choose-a-deployment-method)
- [Connect](#connect)
- [Persistent storage](#persistent-storage)
- [Networking](#networking)
- [Documentation](#documentation)

## Setup

### 1. Check requirements

Use Docker with Compose v2, or rootless Podman. Quadlet additionally requires
Linux, a user systemd manager, cgroup v2, and a compatible Podman version.

The deployment examples use **`ghcr.io/lutvzn/lucoa:latest`**. Pulls need access
to GHCR; private packages require `docker login ghcr.io` or `podman login ghcr.io`.
Local code changes do not publish a new GHCR image; see
[docs/build-and-ci.md](docs/build-and-ci.md#ci-and-publishing-github-and-forgejo).
For reproducible deployments, replace `latest` with a published
`sha-<full-commit-sha>` tag or image digest.

**Linux amd64 is the only validated target.**

### 2. Create a private environment file (optional)

lucoa needs no secrets to start: it creates the dashboard sign-in on first
start. An environment file is only needed for optional settings such as
`LUCOA_IMAGE`, a dashboard password you choose, `HERMES_DASHBOARD_PUBLIC_URL`
behind a reverse proxy, or model provider keys; see
[`.env.example`](.env.example).

```sh
(umask 077; set -C; cp .env.example .env)
```

Keep `.env` private (mode `0600`). It is ignored by Git and excluded from the
image build context.

## Choose a deployment method

Choose **one** method. Every example publishes one port on **all host IPv4
interfaces** and uses init, dropped capabilities, and `no-new-privileges`:

| Host binding | Container port | Purpose |
| --- | --- | --- |
| `0.0.0.0:8787` | `8787` | Hermes dashboard (plain HTTP, username/password sign-in) |

**You control reachability.** Restrict host/network ingress and, if desired,
change the published address before starting. `0.0.0.0` is a bind address, not
a source allowlist. The dashboard refuses every request until you sign in; the
password is generated on first start and its file is named in the container
log; see [Connect](#connect).

| Method | Best for | Restart management |
| --- | --- | --- |
| Docker run | A standalone Docker container | Docker restart policy |
| Docker Compose | Repeatable configuration in one file | Docker restart policy |
| Podman run | A standalone rootless container | Podman restart policy |
| Podman Quadlet | A rootless systemd-managed service | User systemd service |

Do not run two deployments against the same home/workspace volumes. Docker and
Podman use separate image and volume stores.

### Docker run

```sh
docker pull ghcr.io/lutvzn/lucoa:latest
docker run -d --name lucoa --init --restart=unless-stopped \
  --cap-drop=ALL --security-opt=no-new-privileges \
  --stop-timeout=20 \
  --env-file .env \
  -p 0.0.0.0:8787:8787 \
  -v lucoa-home:/home/lutvzn -v lucoa-workspace:/workspace \
  ghcr.io/lutvzn/lucoa:latest
```

Manage with `docker ps --filter name='^lucoa$'`, `docker logs --tail=100 lucoa`,
`docker exec -it lucoa /bin/bash`, and `docker stop` / `docker start`. For
host-reboot recovery, the Docker daemon must also start at boot. Omit
`--env-file .env` if you did not create one.

### Docker Compose

The checked-in [`compose.yaml`](compose.yaml) uses GHCR by default. Set
`LUCOA_IMAGE` in `.env` to select a different published tag or digest.

```sh
docker compose pull
docker compose up -d
docker compose logs --tail=100 lucoa
docker compose exec lucoa /bin/bash
```

`docker compose down` keeps named volumes. **`docker compose down -v` deletes
persistent data.** Compose creates project-prefixed volumes such as
`lucoa_home` and `lucoa_workspace`; switching methods does not migrate data.

### Podman run

Run as your normal host user, not root.

```sh
podman pull ghcr.io/lutvzn/lucoa:latest
podman run -d --name lucoa --init --restart=unless-stopped \
  --cap-drop=ALL --security-opt=no-new-privileges \
  --stop-timeout=20 \
  --env-file .env \
  -p 0.0.0.0:8787:8787 \
  -v lucoa-home:/home/lutvzn -v lucoa-workspace:/workspace \
  ghcr.io/lutvzn/lucoa:latest
```

Manage with `podman ps`, `podman logs`, `podman healthcheck run lucoa`, and
`podman exec -it lucoa /bin/bash`. The restart policy alone does not establish
rootless boot startup; use Quadlet for that.

### Podman Quadlet

[`examples/quadlet/lucoa.container`](examples/quadlet/lucoa.container) runs the
GHCR image as a rootless user service with the `lucoa-home` / `lucoa-workspace`
named volumes. Install it as the host user who will run the service:

```sh
podman pull ghcr.io/lutvzn/lucoa:latest
mkdir -p "$HOME/.config/containers/systemd" "$HOME/.config/lucoa"
chmod 700 "$HOME/.config/lucoa"
# The unit requires this file; it may be empty. Preserve an existing one.
(umask 077; cp -n .env.example "$HOME/.config/lucoa/lucoa.env")
cp examples/quadlet/lucoa.container "$HOME/.config/containers/systemd/"

systemctl --user daemon-reload
systemctl --user start lucoa.service
```

Manage it through systemd (`systemctl --user status|stop|start lucoa.service`,
`journalctl --user -u lucoa.service`), not `podman stop/start`.

- Edit the `PublishPort=` line to choose the published interface.
- `Pull=missing` pulls only if absent; pull explicitly before restarting to update.
- Systemd owns restarts (`Restart=always`).
- Do not run `systemctl --user enable`; `[Install] WantedBy=default.target`
  generates startup integration. Running without a login requires user
  lingering (`loginctl enable-linger <host-user>`, a host administrator
  operation). Boot startup has not been verified here.

After editing the unit, run `systemctl --user daemon-reload` and restart the
service. See the [upstream Quadlet documentation](https://docs.podman.io/en/latest/markdown/podman-systemd.unit.5.html).

## Connect

On first start lucoa creates the dashboard sign-in: user **`lutvzn`** and a
random password, saved in a private file in the home volume. The log names the
file but never prints the password. Read it with:

```sh
podman exec lucoa cat /home/lutvzn/.local/state/lucoa/dashboard-password
```

Open `http://<host>:8787` and sign in. **The password gives full control of
Hermes**, which runs commands as `lutvzn`. To choose your own, run
`podman exec -it lucoa hermes dashboard password` and restart the container,
or set `HERMES_DASHBOARD_BASIC_AUTH_*` in the environment file (see
[docs/hermes.md](docs/hermes.md#dashboard-sign-in)).

Add a model provider in the dashboard (its model and API-key pages), or in a shell:
`podman exec -it lucoa hermes setup` (or `hermes model`). Provider keys and
sign-ins persist in the home volume. You can also chat in a terminal with
`podman exec -it lucoa hermes`, which uses the same sessions and memory.

There is no SSH, SFTP, or terminal login. To move files, have Hermes fetch them
with git, or use `podman cp` / `docker cp` on the host. For maintenance, the
host can still open a shell with `podman exec -it lucoa /bin/bash`.

## Persistent storage

| Container path | Contents | Storage |
| --- | --- | --- |
| `/home/lutvzn` | Configuration, caches, git and SSH client settings | Home volume |
| `/home/lutvzn/.hermes` | Hermes config, provider keys and sign-ins, sessions, memories, skills, cron jobs, plugins, dashboard sign-in hash | Home volume |
| `/home/lutvzn/.local/state/lucoa` | The generated dashboard password, its hash and signing secret, plugin checksums | Home volume |
| `/workspace` | Projects and working files | Workspace volume |
| `/tmp/lucoa-runtime` | Private runtime files | Ephemeral |
| `/opt/hermes` | Hermes Agent and its runtime (root-owned, read-only) | Image |
| `/opt/lucoa` | uv, rtk, PhoneDriver, bw, gh, tea, parakeet-cli and lucoa-stt, rtk's Hermes plugin, the capmonster plugin, PhoneDriver's skill | Image |

Home/config/state/runtime directories are private (`0700`). Installed tools stay
outside persistent mounts so an old home volume does not hide image upgrades.
Backups, restores, and upgrades are in [docs/operations.md](docs/operations.md).

## Networking

The examples bind TCP **8787** to `0.0.0.0`, which exposes it on every host
IPv4 interface allowed by the host/network. Binding an IP is **not**
a source allowlist:

1. Configure host/network ingress rules for port 8787 and choose explicitly
   which clients may reach it. Verify the rules cover the engine's
   published-port forwarding path; generic input-chain or UFW rules may not
   filter Docker-forwarded traffic.
2. Avoid accidental WAN exposure, and check for unintended IPv6 or
   other-interface exposure.
3. If desired, restrict the bind address in `-p`, Compose's port mapping, or
   Quadlet's `PublishPort=`. For local-only use, choose `127.0.0.1`.

This project does not install firewall rules on the host or inside the
container. **The dashboard is plain HTTP**: keep port 8787 on a trusted
network, or bind it to `127.0.0.1` and put an HTTPS reverse proxy on the host in
front of it. Behind a proxy, set `HERMES_DASHBOARD_PUBLIC_URL` to the public
URL (see [docs/hermes.md](docs/hermes.md#behind-a-reverse-proxy)).

## Documentation

- [docs/hermes.md](docs/hermes.md): Hermes dashboard and gateway, sign-in, the runtime, no browser, the rtk plugin, phone control (PhoneDriver), GitHub and Gitea CLIs, Bitwarden CLI, speech to text (Parakeet), updates
- [docs/python.md](docs/python.md): Python with uv, for Hermes's commands
- [docs/operations.md](docs/operations.md): upgrades, backups, maintenance, security boundary
- [docs/build-and-ci.md](docs/build-and-ci.md): local builds, pins, CI and publishing
- [docs/testing.md](docs/testing.md): validation suites
- [lucoa-host](../lucoa-host): host-side builder account and Quadlet CLI
