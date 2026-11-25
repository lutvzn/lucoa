#!/bin/sh
set -eu
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

case "$(uname -m)" in
  x86_64) uv_arch=x86_64; uv_sha=$UV_X64_SHA256 ;;
  aarch64) uv_arch=aarch64; uv_sha=$UV_ARM64_SHA256 ;;
  *) echo 'lucoa: unsupported build architecture' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fetch() { curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }
mkdir -p /opt/lucoa/bin

uv_target="${uv_arch}-unknown-linux-gnu"
fetch "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uv_target}.tar.gz" "$tmp/uv.tar.gz"
verify "$uv_sha" "$tmp/uv.tar.gz"
mkdir "$tmp/uv"
tar -xzf "$tmp/uv.tar.gz" -C "$tmp/uv"
cp "$tmp/uv/uv-${uv_target}/uv" "$tmp/uv/uv-${uv_target}/uvx" /opt/lucoa/bin/
chmod 755 /opt/lucoa/bin/uv /opt/lucoa/bin/uvx
uv --version
uvx --version
