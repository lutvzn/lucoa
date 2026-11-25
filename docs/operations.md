# Operations

## Upgrading from the `node` (UID 1000) image

The runtime account is now `lutvzn` (UID/GID 5997) and the `node` account is gone.
Volumes created by the older image are owned by UID 1000, so the new image cannot
write to them until ownership is moved. Stop the container, then re-own the volumes
before starting the new image:

```sh
podman run --rm --user 0 -v lucoa-home:/home/lutvzn -v lucoa-workspace:/workspace \
  --entrypoint sh localhost/lucoa:NEW -c \
  'chown -R 5997:5997 /home/lutvzn /workspace'
```

Rootless hosts can instead use `podman unshare chown -R 5997:5997` on the volume
mount points. Keep the old volumes until the new image passes a health check, and
consider `--userns=keep-id:uid=5997,gid=5997` so files map to your host user.

**Persistence saves files, not live processes.** Stopping or recreating the
container ends every live process, including a Hermes turn in progress and any
command it was running. Sessions, memories, and cron jobs are stored in
`~/.hermes` and are there after a restart.

## Upgrading from the Ovis image

Ovis, herdr-core, Bun, and podman-remote were removed on 2026-11-24. The image no
longer publishes port 7317 or reads `OVIS_TOKEN`. Before recreating an older deployment on the new image:

- Remove the `7317` port mapping (`-p`, Compose, or Quadlet `PublishPort=`) and
  add `8787` for the Hermes dashboard.
- Remove `OVIS_TOKEN`, `OVIS_TOKEN_FILE`, `LUCOA_BIND_IP`, and
  `LUCOA_SSH_ENABLED` from the environment file.
- SSH was removed later as well; see the next section.
- Retire any Traefik route to port 7317.
- `~/.config/ovis`, `~/.config/herdr-core`, and `~/.local/state/herdr-core` in
  the home volume are no longer used. Delete them yourself after backing up if
  you no longer need them; lucoa does not remove them.

## Upgrading from the Pi Pocket image

Pi Pocket, pi, pi-durable, the Pi Pocket RTK drop-in, donsetch, and Node/fnm
were removed on 2026-11-24; Hermes Agent replaced them. Port 8787 now serves
the Hermes dashboard, so the port mapping stays.

- The Pi Pocket owner link no longer works. Sign in to the dashboard with the
  generated password ([hermes.md](hermes.md#dashboard-sign-in)).
- Pi's provider sign-ins (`~/.pi/agent`) are not carried over: add your
  providers to Hermes again.
- `~/.pi`, `~/.pi-pocket` (Pi Pocket's database, owner token, uploads, and
  drop-ins), and donsetch's caches are no longer used. lucoa does not remove
  them; delete them after backing up if you no longer need them.
- Remove `PI_POCKET_*` settings from the environment file. Behind a reverse
  proxy, add `HERMES_DASHBOARD_PUBLIC_URL`
  ([hermes.md](hermes.md#behind-a-reverse-proxy)).

## Upgrading from the SSH image

SSH, SFTP, Claude Code, the `pi` command and the pi-durable library were removed
on 2026-11-24; the dashboard is the only way in. Before recreating an older
deployment on the new image:

- Remove the `2222` port mapping (`-p`, Compose, or Quadlet `PublishPort=`),
  and any host firewall or proxy rule for it.
- Remove `LUCOA_SSH_AUTHORIZED_KEYS`, `LUCOA_SSH_AUTHORIZED_KEYS_FILE` and any
  public-key file mount. If they remain, the container prints a warning and
  ignores them.
- `~/.ssh/authorized_keys` and `~/.ssh/dropbear_ed25519_host_key` in the home
  volume are no longer used, nor are Claude Code's `~/.claude` and
  `~/.claude.json`. lucoa does not remove them; delete them after backing up
  if you no longer need them. Keep `~/.ssh` itself if Hermes uses keys from it
  for git.

## Backups

The home volume holds provider keys and sign-ins, Hermes's config, sessions and
memories (`~/.hermes`), and the generated dashboard password, hash and signing
secret (`~/.local/state/lucoa`), so treat backups
as secrets. Stop the service first for a consistent copy (`state.db` is a live
SQLite database), then stream each volume
through `tar` in a disposable container. Nothing is written inside the image and
no host bind mount or root access is needed:

```sh
# Use docker instead of podman as appropriate; substitute your volume names.
podman stop lucoa
umask 077
podman run --rm --cap-drop=ALL --security-opt=no-new-privileges \
  -v lucoa-home:/home/lutvzn:ro ghcr.io/lutvzn/lucoa:latest \
  tar -C /home/lutvzn -cf - . > lucoa-home.tar
podman run --rm --cap-drop=ALL --security-opt=no-new-privileges \
  -v lucoa-workspace:/workspace:ro ghcr.io/lutvzn/lucoa:latest \
  tar -C /workspace -cf - . > lucoa-workspace.tar
podman start lucoa
```

Restore into a **new, empty** volume and point a deployment at it, rather than
extracting over a volume in use:

```sh
podman volume create lucoa-home-restored
podman run --rm -i --cap-drop=ALL --security-opt=no-new-privileges \
  -v lucoa-home-restored:/home/lutvzn ghcr.io/lutvzn/lucoa:latest \
  tar -C /home/lutvzn -xf - < lucoa-home.tar
```

The smoke suite exercises this round trip on disposable volumes.

## Use a host project directory

Replace the workspace volume with a bind mount in a local Compose override.
The runtime user must be able to write it:

- Rootful Docker usually needs ownership compatible with UID/GID 5997.
- Rootless Podman uses user-namespace mappings; arrange permissions through the
  host mapping or a deliberate `--userns` strategy.
- SELinux hosts may need a dedicated `:Z` mount label.

Do not recursively change host ownership without reviewing the affected files.
The container never elevates privileges or fixes ownership at startup.

## Maintenance

### Health and restarts

The image health check confirms that port 8787 (the Hermes dashboard) is listening. It reads `/proc` instead of
connecting, so it adds no log entries.

**Unhealthy does not mean restarted.** Docker's restart policy handles process
exits, not a merely unhealthy container. The supplied Quadlet also restarts on
process exit, not health failure. Recovery from a hung process needs separate
external monitoring.

`scripts/supervise.sh` runs the Hermes dashboard and gateway in the
foreground. On `SIGTERM` it stops both and exits 0. If either exits by itself,
it stops the other and exits 1, so the engine's restart policy applies.
Engine-provided init reaps orphaned children. No unattended monitoring is
configured by this repository.

The container log never contains the dashboard password, only the path of the
file that holds it. Anyone who can run `podman exec` as the host user, or read
a backup of the home volume, can read that file.

### Update the image

Updates are image-driven. Keep the same environment file and volumes.

| Deployment | Update procedure |
| --- | --- |
| Docker run | `docker pull ghcr.io/lutvzn/lucoa:latest`; `docker stop lucoa && docker rm lucoa`; repeat the run command |
| Docker Compose | `docker compose pull`, then `docker compose up -d` (retains the binding configured in `.env`) |
| Podman run | `podman pull ghcr.io/lutvzn/lucoa:latest`; `podman stop lucoa && podman rm lucoa`; repeat the run command |
| Quadlet | `lucoa update` (see the [lucoa-host](../../lucoa-host) repository), or pull the configured image as the service's host user and `systemctl --user restart lucoa.service` |

If you pinned a tag/digest, update the image reference deliberately. Use the same
Compose override files during updates.

Removing a container is not permission to delete its volumes. Back up home and
workspace volumes **while stopped**. Treat backups as secrets: they may include
credentials, session histories, and source code.

Update checked-in pins to change bundled tool versions. `hermes update` is
disabled by the image's install-method marker; see
[hermes.md](hermes.md#updates). Manual installation can still modify
user-owned tools. Recreating the container restores image-provided tools
outside persistent mounts.

### Disposable maintenance shells

A command override runs instead of the dashboard and gateway:

```sh
docker run --rm -it ghcr.io/lutvzn/lucoa:latest /bin/bash
podman run --rm -it ghcr.io/lutvzn/lucoa:latest /bin/bash
docker compose run --rm lucoa hermes --version
```

For tasks with no rootless alternative, a command override may run as root
with `--user 0` (the entrypoint prints a warning). Prefer the default `lutvzn`
user. The default workload still refuses to start as root. The image has no `sudo`
or setuid helpers, so root is chosen when the container starts, never gained
from inside it. Root in a rootless-Podman container is your host account, not
host root. Avoid running as root against persistent volumes, because files it
creates there may not be writable by `lutvzn` afterwards.

Direct disposable shells above do not mount persistent data. Use `exec` on the
running service when you need its existing workspace and credentials.

### Security boundary

Anyone with the dashboard password, or access to a connected messaging
platform that Hermes accepts commands from, controls everything accessible to
the runtime user, and so does Hermes.
So does anyone who can run `podman exec` as the host user. **lucoa is not an agent
sandbox.** Non-root execution does not protect files, credentials, or network
services you explicitly make accessible. Mount only what is needed, invite
only people you trust, and do not run untrusted agents alongside sensitive work
under this shared account.
