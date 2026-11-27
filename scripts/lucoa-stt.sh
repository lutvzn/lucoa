#!/bin/sh
# lucoa-stt: transcribe speech with Parakeet TDT 0.6B v3 (q4_0) through
# whisper.cpp's parakeet-cli, for Hermes's command STT provider and for scripts.
#
#   lucoa-stt FILE        print FILE's speech as text (any format FFmpeg reads)
#   lucoa-stt --download  fetch and check the model now instead of on first use
#
# The model (about 356 MB) is downloaded on first use into
# $HERMES_HOME/cache/parakeet (LUCOA_STT_MODEL_DIR overrides it) from the
# Hugging Face commit pinned in /opt/lucoa/versions.env, and checked against
# its SHA-256. Parakeet v3 detects the language itself (25 European languages).
# If the plain transcription is empty, the clip is retried with noise
# reduction, loudness normalization and padding. LUCOA_STT_THREADS sets the
# thread count (default: CPU count, at most 4).
set -eu

versions=${LUCOA_VERSIONS_ENV:-/opt/lucoa/versions.env}
# shellcheck source=build/versions.env
. "$versions"

die() { printf 'lucoa-stt: %s\n' "$*" >&2; exit 1; }
models=${LUCOA_STT_MODEL_DIR:-${HERMES_HOME:-$HOME/.hermes}/cache/parakeet}
model="$models/$PARAKEET_MODEL_FILE"
url="https://huggingface.co/${PARAKEET_MODEL_REPO}/resolve/${PARAKEET_MODEL_COMMIT}/${PARAKEET_MODEL_FILE}"

# The .sha256 file is written only after a verified download, so a partial or
# older model is fetched again rather than trusted.
model_ready() { test -s "$model" && test "$(cat "$model.sha256" 2>/dev/null)" = "$PARAKEET_MODEL_SHA256"; }

ensure_model() {
    model_ready && return 0
    mkdir -p "$models"
    chmod 700 "$models"
    # One download at a time: two voice messages can arrive before the model has.
    exec 9>"$models/.lock"
    flock -w 1800 9 || die "timed out waiting for another model download"
    if ! model_ready; then
        printf 'lucoa-stt: downloading %s (about 356 MB) into %s\n' "$PARAKEET_MODEL_FILE" "$models" >&2
        rm -f "$model.sha256"
        part="$model.part"
        curl --fail --show-error --silent --location --retry 3 --connect-timeout 20 "$url" -o "$part" \
            || { rm -f "$part"; die "model download failed: $url"; }
        printf '%s  %s\n' "$PARAKEET_MODEL_SHA256" "$part" | sha256sum -c --status - \
            || { rm -f "$part"; die "model checksum mismatch: $url"; }
        mv -f "$part" "$model"
        printf '%s\n' "$PARAKEET_MODEL_SHA256" >"$model.sha256"
    fi
    exec 9>&-
}

case "${1:-}" in
    --download) [ $# -eq 1 ] || die "usage: lucoa-stt --download"; ensure_model; exit 0 ;;
    -h|--help) sed -n '2,15s/^# \{0,1\}//p' "$0"; exit 0 ;;
    ''|-*) die "usage: lucoa-stt FILE | lucoa-stt --download" ;;
esac
[ $# -eq 1 ] || die "usage: lucoa-stt FILE | lucoa-stt --download"
input=$1
[ -f "$input" ] && [ -r "$input" ] || die "cannot read $input"

ensure_model
threads=${LUCOA_STT_THREADS:-$(nproc)}
case "$threads" in ''|*[!0-9]*|0) die "LUCOA_STT_THREADS must be a positive number" ;; esac
[ -n "${LUCOA_STT_THREADS:-}" ] || [ "$threads" -le 4 ] || threads=4

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# ffmpeg FILTER OUT: 16 kHz mono 16-bit WAV, as parakeet-cli expects.
convert() {
    # shellcheck disable=SC2086 # $1 is a list of ffmpeg arguments, or none.
    ffmpeg -nostdin -loglevel error -y -i "$input" $1 -ar 16000 -ac 1 -c:a pcm_s16le "$2" \
        || die "ffmpeg could not read $input"
}
transcribe() {
    parakeet-cli -t "$threads" -m "$model" -f "$1" -np >"$tmp/out" 2>"$tmp/err" \
        || { tail -n 5 "$tmp/err" >&2; die "parakeet-cli failed on $input"; }
    tr '\n\t' '  ' <"$tmp/out" | sed 's/  */ /g; s/^ //; s/ $//'
}
spoken() { printf '%s' "$1" | tr -d '[:space:][:punct:]' | grep -q .; }

convert '' "$tmp/plain.wav"
text=$(transcribe "$tmp/plain.wav")
if ! spoken "$text"; then
    convert '-af afftdn=nf=-25,loudnorm,apad=pad_dur=1' "$tmp/clean.wav"
    text=$(transcribe "$tmp/clean.wav")
fi
spoken "$text" || die "no speech recognized in $input"
printf '%s\n' "$text"
