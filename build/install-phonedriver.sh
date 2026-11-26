#!/bin/sh
set -eu
# PhoneDriver (hridaya423/phonedriver): the release binary, checked against the
# SHA-256 pinned in versions.env, into /opt/lucoa/bin. Its Android helper is
# packed into the binary and pushed to the phone over adb when it connects.
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

case "$(uname -m)" in
  x86_64) pd_arch=x86_64; pd_sha=$PHONEDRIVER_X64_SHA256 ;;
  aarch64) pd_arch=aarch64; pd_sha=$PHONEDRIVER_ARM64_SHA256 ;;
  *) echo 'lucoa: unsupported build architecture' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fetch() { curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }
mkdir -p /opt/lucoa/bin /opt/lucoa/share/phonedriver /opt/lucoa/skills/phonedriver

pd_target="phonedriver-${pd_arch}-unknown-linux-gnu"
fetch "https://github.com/hridaya423/phonedriver/releases/download/v${PHONEDRIVER_VERSION}/${pd_target}.tar.gz" "$tmp/pd.tar.gz"
verify "$pd_sha" "$tmp/pd.tar.gz"
mkdir "$tmp/pd"
tar -xzf "$tmp/pd.tar.gz" -C "$tmp/pd"
cp "$tmp/pd/${pd_target}/phonedriver" /opt/lucoa/bin/phonedriver
cp "$tmp/pd/${pd_target}/LICENSE" "$tmp/pd/${pd_target}/NOTICE" /opt/lucoa/share/phonedriver/
chmod 755 /opt/lucoa/bin/phonedriver
test "$(phonedriver version)" = "phonedriver ${PHONEDRIVER_VERSION}"

# PhoneDriver's own agent instructions (`phonedriver skill`, its SKILL.md) as a
# Hermes skill. seed-plugins.sh copies it into $HERMES_HOME/skills/phonedriver.
phonedriver skill >/opt/lucoa/skills/phonedriver/SKILL.md
grep -q '^name: phonedriver$' /opt/lucoa/skills/phonedriver/SKILL.md
