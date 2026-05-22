#!/usr/bin/env python3
"""Transcribe an audio file with faster-whisper. Writes .txt and .srt next to it.

Usage: python3 _transcribe.py <audio_file> [model_size]
  model_size: tiny | base | small | medium | large-v3   (default: medium)

Runs on CPU with int8 quantization. For long audio + GPU, swap device="cuda"
and compute_type="float16".
"""
import os, sys, time
from faster_whisper import WhisperModel

audio = sys.argv[1]
model_size = sys.argv[2] if len(sys.argv) > 2 else "medium"

base = os.path.splitext(os.path.basename(audio))[0]
outdir = os.path.dirname(audio) or "."
out_txt = f"{outdir}/{base}.transcript.txt"
out_srt = f"{outdir}/{base}.transcript.srt"

print(f"[whisper] audio: {audio}", flush=True)
print(f"[whisper] loading {model_size} int8 cpu ...", flush=True)
t0 = time.time()
model = WhisperModel(model_size, device="cpu", compute_type="int8", cpu_threads=8)
print(f"[whisper] model loaded in {time.time()-t0:.1f}s, decoding ...", flush=True)

t0 = time.time()
segments, info = model.transcribe(
    audio,
    beam_size=5,
    vad_filter=True,
    vad_parameters={"min_silence_duration_ms": 500},
)
print(f"[whisper] lang={info.language} ({info.language_probability:.2f}) duration={info.duration:.0f}s", flush=True)

def srt_time(t):
    h = int(t // 3600); t -= h * 3600
    m = int(t // 60); t -= m * 60
    s = int(t); ms = int((t - s) * 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"

txt_f = open(out_txt, "w", encoding="utf-8")
srt_f = open(out_srt, "w", encoding="utf-8")
n = 0
for seg in segments:
    n += 1
    line = seg.text.strip()
    txt_f.write(f"[{srt_time(seg.start)}] {line}\n")
    srt_f.write(f"{n}\n{srt_time(seg.start)} --> {srt_time(seg.end)}\n{line}\n\n")
    if n % 20 == 0:
        txt_f.flush(); srt_f.flush()
        print(f"[whisper] {n} segs audio_t={seg.end:.0f}s wall={time.time()-t0:.0f}s", flush=True)
txt_f.close(); srt_f.close()
print(f"[whisper] DONE {n} segs in {time.time()-t0:.0f}s", flush=True)
print(f"[whisper] txt: {out_txt}", flush=True)
print(f"[whisper] srt: {out_srt}", flush=True)
