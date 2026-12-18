#!/usr/bin/env python3
"""Generate the built-in demo song "Neon Hearts" (128 BPM synth-pop, ~80 s).

The game must ship with at least one song it is allowed to distribute. Commercial K-pop /
J-pop tracks need licences, so the demo track is synthesised from scratch here: no samples,
no third-party audio, free to use in trailers and TikTok/Shorts videos.

Usage:
    python3 tools/generate_demo_track.py              # writes assets/music/neon_hearts_128bpm.ogg
    python3 tools/generate_demo_track.py --wav out.wav

Needs numpy; uses ffmpeg (if installed) to encode OGG Vorbis, otherwise writes WAV.
"""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import wave
from pathlib import Path

try:
    import numpy as np
except ImportError:  # pragma: no cover
    sys.exit("numpy is required: pip install numpy")

RATE = 44100
BPM = 128.0
BEAT = 60.0 / BPM
BAR = BEAT * 4

# Section plan: (name, bars). The first beat of bar 0 is at t = 0.0 (offset 0 in songs.json).
SECTIONS = [("intro", 4), ("verse", 8), ("pre", 4), ("chorus", 8), ("verse", 8), ("chorus", 8), ("outro", 4)]

# vi - IV - I - V in C major (Am F C G): the classic emotional pop loop.
CHORDS = [(57, [57, 60, 64]), (53, [53, 57, 60]), (48, [55, 60, 64]), (55, [55, 59, 62])]
HOOK = [76, 76, 74, 72, 74, None, 72, 69, 72, 74, 76, None, 79, 76, 74, 72]  # 8th notes, 2 bars


def midi_hz(n: float) -> float:
    return 440.0 * 2 ** ((n - 69) / 12)


def env(n: int, attack: float, decay: float) -> np.ndarray:
    t = np.arange(n) / RATE
    a = np.clip(t / max(attack, 1e-4), 0, 1)
    return a * np.exp(-t / max(decay, 1e-4))


def add(buf: np.ndarray, start: float, sig: np.ndarray, gain: float) -> None:
    i = int(round(start * RATE))
    if i >= len(buf):
        return
    j = min(len(buf), i + len(sig))
    buf[i:j] += sig[: j - i] * gain


def kick() -> np.ndarray:
    n = int(0.35 * RATE)
    t = np.arange(n) / RATE
    freq = 45 + 110 * np.exp(-t * 30)
    phase = 2 * np.pi * np.cumsum(freq) / RATE
    return np.sin(phase) * np.exp(-t * 9) + 0.3 * np.sin(phase * 2) * np.exp(-t * 30)


def clap(rng: np.random.Generator) -> np.ndarray:
    n = int(0.25 * RATE)
    t = np.arange(n) / RATE
    noise = rng.uniform(-1, 1, n)
    noise = noise - np.concatenate([[0], noise[:-1]]) * 0.6  # brighten
    bursts = sum(np.exp(-np.maximum(t - d, 0) * 60) * (t >= d) for d in (0.0, 0.012, 0.024))
    return noise * (bursts * 0.5 + np.exp(-t * 18)) * 0.6 + 0.3 * np.sin(2 * np.pi * 190 * t) * np.exp(-t * 25)


def hat(rng: np.random.Generator, length: float = 0.05) -> np.ndarray:
    n = int(length * RATE)
    noise = rng.uniform(-1, 1, n)
    noise = np.diff(np.concatenate([[0], noise]))  # high-pass
    return noise * np.exp(-np.arange(n) / RATE * 70)


def saw(freq: float, dur: float, harmonics: int = 8) -> np.ndarray:
    t = np.arange(int(dur * RATE)) / RATE
    return sum(np.sin(2 * np.pi * freq * k * t) / k for k in range(1, harmonics + 1)) * 0.6


def square(freq: float, dur: float) -> np.ndarray:
    t = np.arange(int(dur * RATE)) / RATE
    vib = 1 + 0.004 * np.sin(2 * np.pi * 5.5 * t) * np.clip(t / 0.15, 0, 1)
    phase = 2 * np.pi * freq * np.cumsum(vib) / RATE
    return sum(np.sin(phase * k) / k for k in (1, 3, 5, 7)) * 0.7


def render() -> np.ndarray:
    rng = np.random.default_rng(2026)
    total_bars = sum(b for _, b in SECTIONS)
    buf = np.zeros(int((total_bars * BAR + 2.0) * RATE))
    k, c = kick(), clap(rng)
    bar = 0
    for name, bars in SECTIONS:
        for local in range(bars):
            t0 = bar * BAR
            root, chord = CHORDS[bar % 4]
            drums = name != "intro" or local >= 2
            full = name in ("chorus", "pre")
            # Drums: four-on-the-floor kick, clap on 2 and 4, off-beat hats.
            for beat in range(4):
                tb = t0 + beat * BEAT
                if name != "outro" or local < 3:
                    add(buf, tb, k, 0.9)
                if drums and beat in (1, 3):
                    add(buf, tb, c, 0.45)
                if drums:
                    add(buf, tb + BEAT / 2, hat(rng), 0.22)
                    if full:
                        add(buf, tb, hat(rng, 0.03), 0.12)
            if name == "pre":  # snare build-up on 16ths in the last bar
                if local == bars - 1:
                    for s in range(16):
                        add(buf, t0 + s * BEAT / 4, c, 0.15 + 0.02 * s)
            # Bass: off-beat 8ths on the chord root.
            if name != "intro":
                for e in range(8):
                    note = saw(midi_hz(root - 12), BEAT / 2 * 0.9, 6) * env(int(BEAT / 2 * 0.9 * RATE), 0.005, 0.12)
                    add(buf, t0 + e * BEAT / 2, note, 0.28 if e % 2 else 0.18)
            # Chords: soft pad in verses, bright off-beat stabs in choruses.
            if full:
                for beat in range(4):
                    stab = sum(saw(midi_hz(n + 12), BEAT * 0.4, 10) for n in chord)
                    add(buf, t0 + beat * BEAT + BEAT / 2, stab * env(len(stab), 0.003, 0.09), 0.09)
            elif name in ("verse", "intro", "outro"):
                pad = sum(saw(midi_hz(n), BAR, 4) for n in chord)
                pad *= np.clip(np.arange(len(pad)) / (0.3 * RATE), 0, 1) * np.clip((len(pad) - np.arange(len(pad))) / (0.2 * RATE), 0, 1)
                add(buf, t0, pad, 0.045)
            # Lead hook in choruses.
            if name == "chorus":
                for i in range(8):
                    n = HOOK[(local % 2) * 8 + i]
                    if n is not None:
                        lead = square(midi_hz(n), BEAT / 2 * 0.95) * env(int(BEAT / 2 * 0.95 * RATE), 0.01, 0.35)
                        add(buf, t0 + i * BEAT / 2, lead, 0.11)
            bar += 1
    # Gentle soft-clip, normalise, and fade the tail.
    buf = np.tanh(buf * 1.2)
    buf /= np.max(np.abs(buf)) + 1e-9
    fade = int(1.5 * RATE)
    buf[-fade:] *= np.linspace(1, 0, fade)
    return (buf * 0.89).astype(np.float32)


def write_wav(path: Path, samples: np.ndarray) -> None:
    pcm = (np.clip(samples, -1, 1) * 32767).astype("<i2")
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", default=str(root / "assets/music/neon_hearts_128bpm.ogg"))
    parser.add_argument("--wav", help="write an uncompressed WAV here instead of OGG")
    args = parser.parse_args()
    samples = render()
    if args.wav:
        write_wav(Path(args.wav), samples)
        print(f"wrote {args.wav} ({len(samples) / RATE:.1f}s)")
        return 0
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    if not shutil.which("ffmpeg"):
        wav = out.with_suffix(".wav")
        write_wav(wav, samples)
        print(f"ffmpeg not found; wrote {wav} instead (update data/songs.json)")
        return 0
    tmp = out.with_suffix(".tmp.wav")
    write_wav(tmp, samples)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(tmp), "-c:a", "libvorbis", "-q:a", "5", str(out)], check=True)
    tmp.unlink()
    print(f"wrote {out} ({len(samples) / RATE:.1f}s, {out.stat().st_size // 1024} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
