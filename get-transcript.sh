#!/usr/bin/env bash
# get-transcript.sh — download audio (and optionally a transcript) from a video URL.
#
# Works with anything yt-dlp supports (YouTube, Bilibili, etc.). All heavy work
# happens inside a docker container so the host stays clean.
#
# Usage:
#   ./get-transcript.sh <URL>                    # subs → audio + whisper transcript
#   ./get-transcript.sh <URL> large-v3           # use a specific whisper model
#   ./get-transcript.sh <URL> --audio-only       # just download audio (.m4a)
#
# Env overrides (defaults assume the "hai" stack: /mnt/data/data/hai ↔ /workspace):
#   CONTAINER         docker container name              (default: hai-1)
#   HOST_MOUNT_ROOT   host side of the bind-mount        (default: /mnt/data/data/hai)
#   CTR_MOUNT_ROOT    container side of the bind-mount   (default: /workspace)
#   OUT_SUBDIR        subdir under the mount root        (default: transcripts)
#
# On a different machine set HOST_MOUNT_ROOT and CTR_MOUNT_ROOT to whatever your
# bind-mount uses. The script writes audio + transcript files to
# $HOST_MOUNT_ROOT/$OUT_SUBDIR/  on the host.

set -euo pipefail

URL="${1:-}"
ARG2="${2:-}"

AUDIO_ONLY="${AUDIO_ONLY:-0}"
MODEL="medium"
case "$ARG2" in
  --audio-only|-a) AUDIO_ONLY=1 ;;
  "") ;;
  *) MODEL="$ARG2" ;;
esac

CONTAINER="${CONTAINER:-hai-1}"
HOST_MOUNT_ROOT="${HOST_MOUNT_ROOT:-/mnt/data/data/hai}"
CTR_MOUNT_ROOT="${CTR_MOUNT_ROOT:-/workspace}"
OUT_SUBDIR="${OUT_SUBDIR:-transcripts}"
HOST_OUT_DIR="${HOST_MOUNT_ROOT}/${OUT_SUBDIR}"
CTR_OUT_DIR="${CTR_MOUNT_ROOT}/${OUT_SUBDIR}"

# Where the python helper lives inside the container. It's expected to be
# mounted from the host (the get-transcript.sh and _transcribe.py both live in
# the same dir on the host, and that dir maps somewhere under CTR_MOUNT_ROOT).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Translate SCRIPT_DIR to its in-container path by replacing HOST_MOUNT_ROOT.
CTR_SCRIPT_DIR="${SCRIPT_DIR/#${HOST_MOUNT_ROOT}/${CTR_MOUNT_ROOT}}"
CTR_HELPER="${CTR_SCRIPT_DIR}/_transcribe.py"

if [ -z "$URL" ]; then
  echo "Usage: $0 <URL> [model | --audio-only]" >&2
  echo "  model: tiny | base | small | medium | large-v3   (default: medium)" >&2
  echo "  --audio-only: just download audio (.m4a), skip subs+whisper" >&2
  exit 2
fi

# Container running?
if ! docker ps --format '{{.Names}}' | grep -qx "$CONTAINER"; then
  echo "container '$CONTAINER' not running. set CONTAINER=<name> if different." >&2
  exit 1
fi

mkdir -p "$HOST_OUT_DIR"

# Make sure tools exist inside container (idempotent, fast if already installed).
echo "[setup] checking tools in $CONTAINER ..."
docker exec "$CONTAINER" bash -c "
  set -e
  command -v yt-dlp >/dev/null || pip install --quiet yt-dlp
  if [ '$AUDIO_ONLY' != '1' ]; then
    command -v ffmpeg >/dev/null || { apt-get update -qq && apt-get install -y -qq ffmpeg; } >/dev/null
    python3 -c 'import faster_whisper' 2>/dev/null || pip install --quiet faster-whisper
  fi
" >/dev/null

# Audio-only fast path: skip subs + whisper.
if [ "$AUDIO_ONLY" = "1" ]; then
  echo "[audio-only] downloading best audio ..."
  AUD_TAG="audio-$(date +%s)"
  docker exec "$CONTAINER" bash -c "
    mkdir -p '$CTR_OUT_DIR' && cd '$CTR_OUT_DIR'
    yt-dlp -f 'bestaudio[ext=m4a]/bestaudio' \
      --output '${AUD_TAG}-%(title).80B.%(ext)s' \
      '$URL' 2>&1 | tail -5
  "
  AUDIO_FILE=$(docker exec "$CONTAINER" bash -c "ls -t '$CTR_OUT_DIR/${AUD_TAG}'-* 2>/dev/null | head -1")
  if [ -z "$AUDIO_FILE" ]; then
    echo "audio download failed." >&2
    exit 1
  fi
  echo
  echo "done. audio:"
  echo "  ${HOST_OUT_DIR}/$(basename "$AUDIO_FILE")"
  exit 0
fi

# Step 1: try built-in subs (manual + auto-generated).
echo "[1/3] trying built-in subtitles ..."
SUB_TAG="subs-$(date +%s)"
docker exec "$CONTAINER" bash -c "
  mkdir -p '$CTR_OUT_DIR' && cd '$CTR_OUT_DIR'
  yt-dlp --skip-download --write-subs --write-auto-subs \
    --sub-langs 'zh.*,en.*' --convert-subs srt \
    --output '${SUB_TAG}-%(title).80B.%(ext)s' \
    '$URL' 2>&1 | tail -5 || true
" || true

# Did we get subs?
SUB_FILE=$(docker exec "$CONTAINER" bash -c "ls -t '$CTR_OUT_DIR/${SUB_TAG}'*.{srt,vtt} 2>/dev/null | head -1" || true)
if [ -n "$SUB_FILE" ]; then
  echo
  echo "got built-in subtitles."
  echo "  ${HOST_OUT_DIR}/$(basename "$SUB_FILE")"
  exit 0
fi

# Step 2: download audio.
echo "[2/3] no subs available. downloading best audio ..."
AUD_TAG="audio-$(date +%s)"
docker exec "$CONTAINER" bash -c "
  cd '$CTR_OUT_DIR'
  yt-dlp -f 'bestaudio[ext=m4a]/bestaudio' \
    --output '${AUD_TAG}-%(title).80B.%(ext)s' \
    '$URL' 2>&1 | tail -5
"
AUDIO_FILE=$(docker exec "$CONTAINER" bash -c "ls -t '$CTR_OUT_DIR/${AUD_TAG}'-* 2>/dev/null | head -1")
if [ -z "$AUDIO_FILE" ]; then
  echo "audio download failed." >&2
  exit 1
fi
echo "  audio: $AUDIO_FILE"

# Step 3: transcribe with whisper.
echo "[3/3] transcribing with faster-whisper '$MODEL' (cpu, int8) ..."
docker exec "$CONTAINER" python3 "$CTR_HELPER" "$AUDIO_FILE" "$MODEL"

BASE=$(basename "$AUDIO_FILE")
BASE_NOEXT="${BASE%.*}"
echo
echo "done. outputs:"
echo "  $HOST_OUT_DIR/${BASE_NOEXT}.transcript.txt"
echo "  $HOST_OUT_DIR/${BASE_NOEXT}.transcript.srt"
echo "  $HOST_OUT_DIR/${BASE}      (audio)"
