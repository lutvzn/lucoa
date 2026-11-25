#!/bin/sh
set -eu
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

case "$(uname -m)" in
  x86_64) rtk_arch=x86_64; rtk_sha=$RTK_X64_SHA256 ;;
  aarch64) rtk_arch=aarch64; rtk_sha=$RTK_ARM64_SHA256 ;;
  *) echo 'lucoa: unsupported build architecture' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fetch() { curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }
mkdir -p /opt/lucoa/bin /opt/lucoa/share/rtk

fetch "https://github.com/rtk-ai/rtk/releases/download/v${RTK_VERSION}/rtk-${rtk_arch}-unknown-linux-musl.tar.gz" "$tmp/rtk.tar.gz"
verify "$rtk_sha" "$tmp/rtk.tar.gz"
mkdir "$tmp/rtk"
tar -xzf "$tmp/rtk.tar.gz" -C "$tmp/rtk"
cp "$tmp/rtk/rtk" /opt/lucoa/bin/rtk
cp "$tmp/rtk/LICENSE" "$tmp/rtk/LICENSE-ENGINE" /opt/lucoa/share/rtk/
chmod 755 /opt/lucoa/bin/rtk
test "$(rtk --version)" = "rtk ${RTK_VERSION}"

# rtk's own Hermes plugin (plugins/rtk-rewrite: a pre_tool_call hook that sends
# terminal commands through `rtk rewrite`), generated into a scratch Hermes
# home. seed-plugins.sh copies it into $HERMES_HOME/plugins without enabling it.
HERMES_HOME="$tmp/hermes" rtk init --agent hermes >/dev/null
mkdir -p /opt/lucoa/plugins
cp -R "$tmp/hermes/plugins/rtk-rewrite" /opt/lucoa/plugins/
test -f /opt/lucoa/plugins/rtk-rewrite/__init__.py
test -f /opt/lucoa/plugins/rtk-rewrite/plugin.yaml
