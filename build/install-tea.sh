#!/bin/sh
set -eu
# Gitea CLI (gitea.com/gitea/tea): the release binary from dl.gitea.com,
# checked against the SHA-256 pinned in versions.env, into /opt/lucoa/bin. Its
# logins live in the home ($XDG_CONFIG_HOME/tea), not here.
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

case "$(uname -m)" in
  x86_64) tea_arch=amd64; tea_sha=$TEA_X64_SHA256 ;;
  aarch64) tea_arch=arm64; tea_sha=$TEA_ARM64_SHA256 ;;
  *) echo 'lucoa: unsupported build architecture' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fetch() { curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }
mkdir -p /opt/lucoa/bin /opt/lucoa/share/tea

fetch "https://dl.gitea.com/tea/${TEA_VERSION}/tea-${TEA_VERSION}-linux-${tea_arch}" "$tmp/tea"
verify "$tea_sha" "$tmp/tea"
install -m 755 "$tmp/tea" /opt/lucoa/bin/tea
fetch "https://gitea.com/gitea/tea/raw/tag/v${TEA_VERSION}/LICENSE" "$tmp/LICENSE"
verify "$TEA_LICENSE_SHA256" "$tmp/LICENSE"
install -m 644 "$tmp/LICENSE" /opt/lucoa/share/tea/LICENSE
# tea colours the version even when piped; match the number alone.
HOME="$tmp" XDG_CONFIG_HOME="$tmp/config" /opt/lucoa/bin/tea --version | grep -q "Version: .*${TEA_VERSION}"
