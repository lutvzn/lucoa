#!/bin/sh
set -eu
# Bitwarden CLI (bitwarden/clients): the npm package @bitwarden/cli (its
# open-source build), installed with `npm ci` from build/bw/package-lock.json,
# which pins every package's integrity hash. It runs on Hermes's Node.js
# (/usr/local/bin/node), so the image carries no second Node runtime; the
# release binary bundles its own (about 124 of its 143 MB). Runs in the
# throwaway `bw` stage, which has Hermes's node and npm; the result is copied to
# /opt/lucoa. bw's vault data lives in the home ($XDG_CONFIG_HOME/Bitwarden CLI).
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

src=/tmp/lucoa-build/bw
lib=/opt/lucoa/lib/bw
pinned=$(node -p 'require(process.argv[1]).dependencies["@bitwarden/cli"]' "$src/package.json")
[ "$pinned" = "$BW_VERSION" ] || { echo "lucoa: build/bw/package.json pins bw $pinned, versions.env $BW_VERSION" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fetch() { curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }
mkdir -p "$lib" /opt/lucoa/bin /opt/lucoa/share/bw
cp "$src/package.json" "$src/package-lock.json" "$lib/"
# --ignore-scripts: no package's install script runs (only core-js has one, a
# banner). Source maps are dropped (about 19 MB); Node never loads them unless
# started with --enable-source-maps.
(cd "$lib" && HOME="$tmp" npm_config_cache="$tmp/npm-cache" npm ci --omit=dev --ignore-scripts \
    --no-audit --no-fund --no-update-notifier --loglevel=warn)
find "$lib/node_modules" -name '*.map' -type f -delete
ln -s ../lib/bw/node_modules/@bitwarden/cli/build/bw.js /opt/lucoa/bin/bw
version=$(node -p 'require(process.argv[1]).version' "$lib/node_modules/@bitwarden/cli/package.json")
[ "$version" = "$BW_VERSION" ] || { echo "lucoa: installed bw $version, expected $BW_VERSION" >&2; exit 1; }
# The npm package ships no license file; LICENSE_GPL.txt from the release tag.
fetch "https://raw.githubusercontent.com/bitwarden/clients/cli-v${BW_VERSION}/LICENSE_GPL.txt" "$tmp/LICENSE_GPL.txt"
verify "$BW_LICENSE_SHA256" "$tmp/LICENSE_GPL.txt"
install -m 644 "$tmp/LICENSE_GPL.txt" /opt/lucoa/share/bw/LICENSE_GPL.txt
# No `bw --version` here: every bw command first fetches its server's config
# (api.bitwarden.com by default). tests/smoke.sh checks the version offline.
