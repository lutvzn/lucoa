#!/bin/sh
set -eu
# GitHub CLI (cli/cli): the release tarball, checked against the SHA-256 pinned
# in versions.env, into /opt/lucoa/bin. Its sign-in and settings live in the
# home ($XDG_CONFIG_HOME/gh), not here.
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

case "$(uname -m)" in
  x86_64) gh_arch=amd64; gh_sha=$GH_X64_SHA256 ;;
  aarch64) gh_arch=arm64; gh_sha=$GH_ARM64_SHA256 ;;
  *) echo 'lucoa: unsupported build architecture' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fetch() { curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }
mkdir -p /opt/lucoa/bin /opt/lucoa/share/gh

gh_dir="gh_${GH_VERSION}_linux_${gh_arch}"
fetch "https://github.com/cli/cli/releases/download/v${GH_VERSION}/${gh_dir}.tar.gz" "$tmp/gh.tar.gz"
verify "$gh_sha" "$tmp/gh.tar.gz"
tar -xzf "$tmp/gh.tar.gz" -C "$tmp" "${gh_dir}/bin/gh" "${gh_dir}/LICENSE"
install -m 755 "$tmp/${gh_dir}/bin/gh" /opt/lucoa/bin/gh
install -m 644 "$tmp/${gh_dir}/LICENSE" /opt/lucoa/share/gh/LICENSE
GH_CONFIG_DIR="$tmp/config" /opt/lucoa/bin/gh --version | grep -q "^gh version ${GH_VERSION} "
