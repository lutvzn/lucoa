# Testing

Run smoke tests against a **disposable deployment**, never the live instance:

```sh
sh tests/smoke.sh lucoa:local

# Rootless Podman:
CONTAINER_ENGINE=podman sh tests/smoke.sh localhost/lucoa:local

# Optional bounded readiness soak (seconds, maximum 86400):
LUCOA_SOAK_SECONDS=60 CONTAINER_ENGINE=podman sh tests/smoke.sh localhost/lucoa:local
```

The main smoke suite creates disposable volumes, publishes no ports, and checks
the following:

- non-root tools;
- the Debian base, and the Hermes pin as recorded in the install stamp;
- that `/opt/hermes` holds build output only (no `.git`, tests, desktop app,
  dev `node_modules` or uv cache), is root-owned and not writable by lutvzn,
  and that the Hermes home holds no copy of it;
- that no browser is present;
- rtk's Hermes plugin: how it is placed, edited, deleted, and updated in the home, and its hook rewriting a `terminal` command;
- bw: its version offline on Hermes's Node.js (the npm package, no source maps, no second Node), its license, and `bw status` writing its data to the home rather than the image, and Hermes's vault detecting it;
- gh and tea: their versions and licenses; `ip`, `ss`, `dig`, `sqlite3`, `rsync` and `pdftotext` working unprivileged and offline (pdftotext on a PDF the test writes); that no gnupg agent and no file capability is present;
- parakeet-cli and lucoa-stt: parakeet-cli running on the libraries in the image, whisper.cpp's license, and lucoa-stt failing cleanly offline on the model download (no partial file, a private model directory); with `LUCOA_TEST_STT_MODEL_DIR` (a readable copy of the downloaded model) and `LUCOA_TEST_STT_CLIP` (whisper.cpp's `samples/jfk.wav`) set, a real transcription of that clip;
- PhoneDriver: its skill's seeding, its MCP server answering `initialize`, `tools/list` and `devices` over stdio, and adb's server listening on loopback only (no phone attached);
- that removed components are absent: SSH, SFTP, Claude Code, Pi Pocket, the `pi` command, donsetch, fnm, Ovis, herdr-core, Bun, podman-remote, and the official image's s6, docker-cli and compilers;
- that an old `LUCOA_SSH_*` setting is ignored with a warning;
- refusal to serve as root;
- readiness, and that only port 8787 listens;
- that both Hermes services run as `lutvzn`;
- private directory and file modes;
- file persistence;
- clean shutdown, and exit status 1 when a service exits by itself;
- backup/restore.

For the dashboard it checks, from inside the container (`tests/dashboard.py`):

- the generated sign-in: anonymous requests are redirected or get 401;
- a wrong password or username gets 401, and the password signs in;
- no response contains the password, its hash, or the signing secret;
- the password is not in the container log;
- the sign-in survives recreation unchanged.
- the generated hash and secret reach the dashboard process only (not the
  gateway) and are not written to `config.yaml`;
- an owner-set sign-in (environment, `~/.hermes/.env`, or `config.yaml`) stops
  lucoa from generating one;
- Hermes uses the image's tool store, and the bundled skills Hermes copies into
  the home stay readable by the next container.

Test output never shows the password. The suite publishes no ports
and does not modify the firewall.

The CI scripts wrap the same checks: `sh ci/install-tools.sh && sh ci/lint.sh &&
sh ci/build.sh lucoa:local && sh ci/test.sh lucoa:local && sh ci/scan.sh lucoa:local`.

Rootless Podman execution has been verified. A real model turn, messaging platforms, the dashboard from another device
over the LAN or behind a proxy, Docker/Compose execution, hosted CI,
Quadlet runtime/boot startup, real provider login, LAN filtering, long-duration
soak, and arm64 need further validation. See [`PLAN.md`](../PLAN.md) for results
and remaining work.
