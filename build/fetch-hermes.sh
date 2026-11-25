#!/bin/sh
# Fetches the Hermes Agent source (NousResearch/hermes-agent, MIT) at the pinned
# release commit into /opt/hermes, the way the official image's build context
# sees it. Runs in a throwaway build stage.
#
# git checks the content against the commit hash, and the release tag must name
# the same commit. While .git is still there, Hermes's own
# scripts/write_install_stamp.py records the commit in install-stamp.json: in a
# tree without .git, Hermes reads its version and commit from that stamp.
# Then .git and everything upstream's .dockerignore keeps out of its image
# (tests, the docs site, packaging, desktop app sources, ...) are removed.
set -eu
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

src=/opt/hermes
repo=https://github.com/NousResearch/hermes-agent
mkdir -p "$src"
cd "$src"
git init -q
git fetch -q --depth 1 "$repo" "$HERMES_COMMIT" "refs/tags/v${HERMES_VERSION}:refs/tags/v${HERMES_VERSION}"
git -c advice.detachedHead=false checkout -q "$HERMES_COMMIT"
test "$(git rev-parse HEAD)" = "$HERMES_COMMIT"
test "$(git rev-parse "v${HERMES_VERSION}^{commit}")" = "$HERMES_COMMIT"

# updateMechanism external: the image is rebuilt, Hermes never updates itself.
python3 scripts/write_install_stamp.py --output install-stamp.json --source git \
    --commit "$HERMES_COMMIT" --base-version "$HERMES_VERSION" --distance 0 \
    --distribution docker --update-mechanism external --runtime-dir "$src/tools"
jq -e --arg c "$HERMES_COMMIT" --arg v "$HERMES_VERSION" \
    '.commit == $c and .baseVersion == $v and .displayVersion == $v and .dirty == false' \
    install-stamp.json >/dev/null

# Upstream .dockerignore (patterns anchored at the repository root).
rm -rf .git .gitignore .gitmodules .github .gitattributes .mailmap .envrc .hadolint.yaml \
    tests website nix flake.nix flake.lock packaging plans .plans .hermes infographic \
    data .hermes-docker .notebooklm-home hermes-config runtime \
    dist build venv env ENV .venv .cache .build .uv-cache .pip-cache \
    .notebooklm-cli-venv .notebooklm-playwright .pytest_cache .coverage htmlcov \
    .vscode .idea buildkitd.toml docker-container-buildkitd.toml log.txt \
    ui-tui/dist ui-tui/packages/hermes-ink/dist plugins/hermes-achievements/docs
find . -maxdepth 1 \( -name '*.md' -o -name '*.png.bak' -o -name '*.tar.gz' -o -name '*.tgz' \
    -o -name '.env' -o \( -name '.env.*' ! -name .env.example \) \) -exec rm -rf {} +
find . \( -name node_modules -o -name __pycache__ \) -prune -exec rm -rf {} +
# The Desktop app and its Webapp are not built here: apps/shared is a workspace
# dependency of the dashboard.
find apps -mindepth 1 -maxdepth 1 ! -name shared -exec rm -rf {} +
find assets -mindepth 1 -maxdepth 1 ! -name nous-girl-black.svg ! -name nous-girl-white.svg \
    ! -name dmg-volume.png ! -name backgrounds -exec rm -rf {} +
