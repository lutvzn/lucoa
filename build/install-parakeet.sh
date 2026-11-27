#!/bin/sh
set -eu
# whisper.cpp's parakeet-cli (ggml-org/whisper.cpp): built from the release
# tag's source archive, checked against the SHA-256 pinned in versions.env, into
# /opt/lucoa/bin. Runs in a throwaway stage that has cmake and g++; only the
# binary and the licenses reach the image. Statically linked against whisper.cpp
# and ggml, without OpenMP, so it needs only libc, libm, libstdc++ and libgcc_s.
# No -march=native: x86-64 builds target AVX2/FMA/F16C/BMI2 (Intel Haswell and
# AMD Excavator, 2013-2015, and later) so the image runs on any such host, not
# only the build machine. The model is not here: lucoa-stt downloads it into
# the Hermes home on first use.
# shellcheck source=build/versions.env
. /tmp/lucoa-build/versions.env

case "$(uname -m)" in
  x86_64) cpu_flags='-DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_BMI2=ON' ;;
  aarch64) cpu_flags='' ;;
  *) echo 'lucoa: unsupported build architecture' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 \
  "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v${WHISPERCPP_VERSION}.tar.gz" -o "$tmp/src.tar.gz"
printf '%s  %s\n' "$WHISPERCPP_SHA256" "$tmp/src.tar.gz" | sha256sum -c -
tar -xzf "$tmp/src.tar.gz" -C "$tmp"
src="$tmp/whisper.cpp-${WHISPERCPP_VERSION}"

# shellcheck disable=SC2086
cmake -B "$tmp/build" -S "$src" -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF -DGGML_CCACHE=OFF \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF $cpu_flags
cmake --build "$tmp/build" --target parakeet-cli -j "$(nproc)"

mkdir -p /opt/lucoa/bin /opt/lucoa/share/whisper.cpp
install -m 755 -s "$tmp/build/bin/parakeet-cli" /opt/lucoa/bin/parakeet-cli
install -m 644 "$src/LICENSE" /opt/lucoa/share/whisper.cpp/LICENSE
/opt/lucoa/bin/parakeet-cli --help >/dev/null 2>&1
