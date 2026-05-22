# toolbox

Personal scripts to cut down repeated workflows. Each tool runs inside a
docker container so the host stays clean and the same script works across
machines as long as a bind-mount + container exist.

## Tools

### `get-transcript.sh` — download a video transcript

Hand it any URL that yt-dlp supports (YouTube, Bilibili, etc.) and it will:

1. Try the platform's built-in subtitles (manual + auto-generated, zh/en).
2. If none, download the best audio (`.m4a`) and run faster-whisper on CPU.
3. Or skip both steps and just grab the audio with `--audio-only`.

```bash
./get-transcript.sh <URL>                  # subs → audio + whisper
./get-transcript.sh <URL> large-v3         # use a larger whisper model
./get-transcript.sh <URL> --audio-only     # just the audio, no transcript
```

Default env, override as needed:

| Var | Default | Purpose |
| --- | --- | --- |
| `CONTAINER` | `hai-1` | docker container to run yt-dlp + whisper in |
| `HOST_MOUNT_ROOT` | `/mnt/data/data/hai` | host side of the bind mount |
| `CTR_MOUNT_ROOT` | `/workspace` | container side of the bind mount |
| `OUT_SUBDIR` | `transcripts` | subdir under the mount root where files land |

On a different machine, set `HOST_MOUNT_ROOT` and `CTR_MOUNT_ROOT` to match
the container's bind mount. The script writes audio + transcript files to
`$HOST_MOUNT_ROOT/$OUT_SUBDIR/` on the host.

The script auto-installs `yt-dlp`, `ffmpeg`, and `faster-whisper` inside the
container the first time. Subsequent runs skip the install check fast.

## Layout

```
toolbox/
|-- README.md
|-- get-transcript.sh    Public entry point.
`-- _transcribe.py       Whisper helper (called by get-transcript.sh).
```

## Adding a new tool

Drop a new script in the repo root, prefix internal helpers with `_`, and add
a short section to this README. Keep tools self-contained — each one should
work standalone without requiring the others.
