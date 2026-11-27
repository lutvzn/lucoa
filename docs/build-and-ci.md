# Building and CI

### Build locally instead of pulling

```sh
docker build -t lucoa:local .
# Rootless Podman: retain the image health check with Docker image format.
podman build --format docker -t localhost/lucoa:local .
```

Use that local image name instead of GHCR in direct-run commands. For Compose,
set `LUCOA_IMAGE=lucoa:local` in `.env` after building and run
`docker compose up -d --pull never`. For Quadlet, set
`Image=localhost/lucoa:local` and `Pull=never`, then reload/restart the service.

Local builds need access to the container registry, Debian repositories, GitHub,
and the package sources Hermes's build uses (its pinned Python, Node.js, FFmpeg,
ripgrep and uv downloads, PyPI, npm), but never provider credentials. The Hermes
stages take several minutes.

`sh ci/build.sh IMAGE` does the same with Docker or Podman (it adds
`--format docker` for Podman) and refuses non-x86_64 hosts.

### Extra Debian packages

Add packages at build time, for example a compiler toolchain for Python native
extensions:

```sh
podman build --format docker --build-arg EXTRA_APT_PACKAGES="gcc make" \
  -t localhost/lucoa:full .
# Or: LUCOA_EXTRA_APT_PACKAGES="gcc make" sh ci/build.sh localhost/lucoa:full
```

Only Debian package-name characters are accepted. Extra packages must work
unprivileged: the build still strips every setuid/setgid bit, and the smoke
suite still requires that no privilege-escalation tool is present.

### Keep pins current

[`ci/bump-versions.mjs`](../ci/bump-versions.mjs) checks every pin (uv, rtk, PhoneDriver, bw, gh, tea, whisper.cpp,
the Parakeet model, Hermes Agent, the base image digest, CI tools, and workflow action SHAs) and can
rewrite them with fresh checksums:

```sh
node ci/bump-versions.mjs                       # report only
node ci/bump-versions.mjs --write               # update all pins
node ci/bump-versions.mjs --write --only uv,hermes
```

Releases younger than 14 days are skipped (`--min-age-days N`) and pins are
never downgraded. For Hermes it records the release tag and its commit. The base
image is the current `debian:trixie-slim` index digest. arm64 checksums are kept in step even though only amd64 is built.
Nothing is built by the script: rebuild and run both test suites before
committing new pins. Set `LUCOA_GITHUB_API_TOKEN` to avoid GitHub's anonymous
API rate limit.

### Included versions

| Component | Pin |
| --- | --- |
| Base | `debian:trixie-slim` (Debian 13), digest pinned in `Dockerfile` |
| Hermes Agent | 0.23.4 (Nous Research, MIT): release tag and commit pinned in `build/versions.env`, built into `/opt/hermes` (see below). Its toolchain (Python 3.14, Node.js, npm, FFmpeg, ripgrep, uv; pnpm at build time only) comes from its `pm/lock.json`, SHA-256 checked, and its Python and Node dependencies from `uv.lock` and `pnpm-lock.yaml`. See [hermes.md](hermes.md) |
| Python 3 | Hermes's own Python 3.14 (from its `pm/lock.json`) as `python3`; Debian's python3 is used only in build stages |
| uv / uvx (glibc) | 0.13.9 |
| RTK | `rtk` 1.2.1, static musl build, SHA-256 pinned in `build/versions.env`; Apache-2.0 with a BUSL-1.1 engine (licenses in `/opt/lucoa/share/rtk`). Its Hermes plugin (`rtk-rewrite`) is generated at build time into `/opt/lucoa/plugins` |
| PhoneDriver | `phonedriver` 0.1.7, glibc build, SHA-256 pinned in `build/versions.env`; AGPL-3.0, its Android helper with scrcpy code under Apache-2.0 (LICENSE and NOTICE in `/opt/lucoa/share/phonedriver`). 0.1.7 was pinned 5 days after release, inside the 14-day age rule, because it is a security release over 0.1.6. Its skill (`phonedriver skill`) is generated at build time into `/opt/lucoa/skills` |
| Bitwarden CLI | `bw` 2026.10.1, the npm package `@bitwarden/cli` (Bitwarden's open-source build, published with SLSA provenance), run on Hermes's Node.js. `build/bw/package.json` pins it and `build/bw/package-lock.json` every dependency's integrity hash; the `bw` build stage runs `npm ci --ignore-scripts` with Hermes's npm into `/opt/lucoa/lib/bw` (about 69 MB, source maps removed). `BW_VERSION` and `LICENSE_GPL.txt` from the `cli-v` tag are pinned in `build/versions.env` (license in `/opt/lucoa/share/bw`); GPL-3.0. `ci/bump-versions.mjs` takes the age from npm's publish time and regenerates the lockfile with `npm install --package-lock-only --before=<cutoff>`, so dependencies follow the age rule too. Not the release binary (Node.js 22 bundled, 143 MB) or the `bw-bit-*` build (Bitwarden-licensed Secrets Manager) |
| GitHub CLI | `gh` 2.104.0, static Go build, SHA-256 pinned in `build/versions.env`; MIT (LICENSE in `/opt/lucoa/share/gh`). `GH_TELEMETRY=0` and `GH_NO_UPDATE_NOTIFIER=1` are set in the image |
| Gitea CLI | `tea` 0.16.0, static Go binary from `dl.gitea.com`, SHA-256 pinned in `build/versions.env` with its LICENSE from the tag on gitea.com (in `/opt/lucoa/share/tea`); MIT. `ci/bump-versions.mjs` reads gitea.com's releases API and dl.gitea.com's `.sha256` files |
| Speech to text | `parakeet-cli` from whisper.cpp 1.9.5 (MIT), built from the tag's source archive (SHA-256 pinned in `build/versions.env`) in a throwaway `parakeet` stage with cmake and g++ (`build/install-parakeet.sh`): whisper.cpp and ggml linked statically, no OpenMP, x86-64 built for AVX2/FMA/F16C/BMI2 rather than `-march=native`; 2.5 MB, needing only libc, libm, libstdc++ and libgcc_s. `lucoa-stt` (`scripts/lucoa-stt.sh`) wraps it. The model, Parakeet TDT 0.6B v3 in ggml-org's q4_0 conversion (NVIDIA, CC-BY-4.0, 356 MB), is not in the image: its Hugging Face commit and SHA-256 are pinned in `build/versions.env` and `lucoa-stt` downloads it on first use. `ci/bump-versions.mjs` hashes the source archive itself and reads the model's SHA-256 from Hugging Face's LFS metadata |
| adb | Debian trixie's `adb` package (34.0.5), unpinned like the other apt packages |
| Extra CLI tools | Hermes's ripgrep as `rg`; Debian `git`, `openssh-client` (client only; no SSH server), `jq`, `less`, `procps`, `curl`, `unzip`, `xz-utils`, `iproute2` (`ip`, `ss`), `bind9-dnsutils` (`dig`, `nslookup`, `host`), `rsync` (no daemon runs), `sqlite3`, `poppler-utils` (`pdftotext` and the other poppler tools), and `gpg`, listed so poppler's `libgpgme` depends on it rather than pulling in the gnupg suite (gpg-agent, dirmngr, gpgsm, pinentry). Together about 41 MB in `/usr` |

### Hermes build

The Dockerfile follows Hermes's own Dockerfile at the pinned commit, in
throwaway stages; only `/opt/hermes` reaches the final image:

1. `build/fetch-hermes.sh` fetches the pinned commit, checks that the release
   tag names it, writes `install-stamp.json` with Hermes's
   `scripts/write_install_stamp.py` (commit, version, `distribution: docker`,
   `updateMechanism: external`), then deletes `.git` and everything upstream's
   `.dockerignore` keeps out of its image.
2. Hermes's `pm` installs its pinned uv, Node.js and npm, FFmpeg and ripgrep
   into `/opt/hermes/tools`, and its worker environment into `pm-runtime`.
   Chromium is not installed.
3. `pm.build_env --sealed` builds `/opt/hermes/.venv` from `uv.lock` with the
   extras `all`, `messaging`, `anthropic` and `documents`. The uv cache stays
   in the stage.
4. The terminal UI and dashboard are built with pnpm in their own stage; only
   their output and a copy of TypeScript (for Hermes's TypeScript checks) are
   kept.
5. Hermes's `docker.build_agent` assembles the tree, then the build adds
   `.install_method` (`docker`), `/etc/hermes/image-provenance.json` (so
   `hermes update` says to pull a new image), and the SELinux
   `sitecustomize.py` (see [hermes.md](hermes.md#hermes-home-and-runtime)),
   and makes the tree root-owned and not group- or world-writable.

Not taken from the official image: its s6-overlay supervisor and root start,
Chromium, the SQLite rebuild (Hermes's Python bundles a new enough SQLite), the
desktop Webapp, the iMessage sidecar, tmux, docker-cli and the compilers.

Upstream archives are SHA-256 checked against [`build/versions.env`](build/versions.env).
Debian repositories are not snapshotted, so OS builds are not bit-for-bit
reproducible.

## CI and publishing (GitHub and Forgejo)

Both platforms run the same scripts in [`ci/`](ci); the workflow files are thin
wrappers. Only **linux/amd64** is built, and the scripts refuse other runners.

| Script | Purpose |
| --- | --- |
| `ci/install-tools.sh` | Checksum-pinned ShellCheck, hadolint, Trivy, cosign ([`ci/tools.env`](ci/tools.env)) into `.ci/bin` |
| `ci/lint.sh` | Shell/JS/Python syntax, ShellCheck, hadolint ([`.hadolint.yaml`](.hadolint.yaml)) |
| `ci/build.sh IMAGE` | Docker or Podman build with OCI labels |
| `ci/test.sh IMAGE` | Disposable smoke suite |
| `ci/scan.sh IMAGE` | Trivy scan and CycloneDX SBOM in `.ci/out/`; fails on fixable CRITICAL issues |
| `ci/publish.sh IMAGE` | Tag, push, and optionally sign/attest |

The engine is `CONTAINER_ENGINE` if set, otherwise Docker, then Podman. Scan
policy: `LUCOA_SCAN_FAIL_SEVERITY` (default `CRITICAL`, or `none`) and
`LUCOA_SCAN_REPORT_SEVERITY` (default `HIGH,CRITICAL`).

| Workflow | GitHub (`.github/workflows`) | Forgejo (`.forgejo/workflows`) |
| --- | --- | --- |
| Container: lint, build, test, scan | push, pull request, manual | push, manual (no pull requests) |
| Publish | `v*` tags, manual | `v*` tags, manual |
| Weekly freshness: pin report plus no-cache rebuild/test/scan | Mondays 05:17 UTC, manual | Same |

Freshness runs only *report* newer pins. Apply them with
`node ci/bump-versions.mjs --write`, then commit through normal CI.

### Image tags

| Tag | When published |
| --- | --- |
| `sha-<full-commit-sha>` | Every successful publish run |
| `X.Y.Z` and `X.Y` | Pushing tag `vX.Y.Z` (pre-releases like `v1.0.0-rc.1` get only `1.0.0-rc.1`) |
| `latest` | Stable `vX.Y.Z` tags, or a manual run with **Also tag as latest** |

Publishing runs lint, build, both test suites, and the scan first. It does **not**
deploy or restart containers. A manual workflow must exist on the default branch
to show **Run workflow**. Since `latest` can be published from any selected
branch, choose carefully.

### GitHub (GHCR)

Open **Actions → Publish container to GHCR → Run workflow**, or push a `v*` tag.
Images go to `ghcr.io/<owner>/<repo>` using the automatic `GITHUB_TOKEN` with
`packages: write`; repository or organization policy must allow it. New packages
may start private, and private pulls need registry authentication. SBOMs and
scan reports are uploaded as workflow artifacts.

### Forgejo

Forgejo uses `.forgejo/workflows` and ignores `.github/workflows` while it exists.

1. **Register an x86_64 host runner** with the label `lucoa-host:host`, so jobs
   run directly on a machine with a real container engine (Docker, or rootless
   Podman as the runner user). The host needs `git`, `curl`, `node` (for the
   checkout action and bump script), and `python3`. Set `CONTAINER_ENGINE=podman` in the runner's
   environment to force Podman.
2. **Security:** host runners have no isolation, so these workflows do not
   trigger on pull requests. Use a dedicated runner account, never an account
   running production services, and keep its engine free of production
   containers.
3. **Registry secrets** (repository or organization): `REGISTRY_TOKEN`, an
   access token with package write scope (required; the automatic workflow token
   is not used for pushes), and optionally `REGISTRY_USER` (token owner, which
   defaults to the triggering user). Images go to `<forgejo-host>/<owner>/<repo>`.
   The Forgejo instance must serve its registry at the host root.
4. Optional `LUCOA_GITHUB_API_TOKEN` secret: a *GitHub* token for the weekly pin
   report's API rate limit. The Forgejo token is never sent to GitHub.

Actions are pinned to commit SHAs from `https://data.forgejo.org`, Forgejo's
mirror, which carries the same commit as GitHub. The bump script refuses to
update a pin if the mirror and GitHub disagree.

### Signing (optional, both platforms)

With a `COSIGN_PRIVATE_KEY` secret (and `COSIGN_PASSWORD` if the key is
encrypted), publish signs the pushed digest and attaches the CycloneDX SBOM as a
signed attestation. Without the secret, publishing still works and reports that
the image is unsigned.

```sh
cosign generate-key-pair        # store cosign.key + password as secrets; keep cosign.pub
cosign verify --key cosign.pub ghcr.io/<owner>/<repo>:latest
cosign verify-attestation --key cosign.pub --type cyclonedx ghcr.io/<owner>/<repo>:latest
```

Cosign's default signing configuration records signatures in Sigstore's
**public** Rekor transparency log (image digest and signature, not image
contents). For private registries where that is unwanted, pass a custom
configuration through `COSIGN_SIGN_ARGS` (for example
`--signing-config FILE`).
