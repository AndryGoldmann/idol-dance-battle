#!/usr/bin/env python3
"""Generate the built-in demo songs (synth-pop, 80 s each) from scratch.

The game must ship with songs it is allowed to distribute. Commercial K-pop / J-pop tracks need
licences, so every demo track is synthesised here: no samples, no third-party audio, free to use in
trailers and TikTok/Shorts videos.

Usage:
    python3 tools/generate_demo_track.py              # writes assets/music/neon_hearts_128bpm.ogg
    python3 tools/generate_demo_track.py --all        # writes every track in TRACKS
    python3 tools/generate_demo_track.py --wav out.wav

Needs numpy; uses ffmpeg (if installed) to encode OGG Vorbis, otherwise writes WAV.
After adding a track, add its entry to data/songs.json (bpm must match the BPM below).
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

# Section plan: (name, bars). The first beat of bar 0 is at t = 0.0 (offset 0 in songs.json).
SECTIONS = [("intro", 4), ("verse", 8), ("pre", 4), ("chorus", 8), ("verse", 8), ("chorus", 8), ("outro", 4)]

# Each track: file name, song id in songs.json, tempo, random seed, chord loop and lead hook.
# Chords are (bass MIDI note, triad MIDI notes); the loop repeats every 4 bars.
# HOOK is 16 eighth-note slots (2 bars): MIDI note, or None for a rest.
TRACKS = [
    {
        "id": "neon_hearts",
        "file": "neon_hearts_128bpm.ogg",
        "bpm": 128.0,
        "seed": 2026,
        # vi - IV - I - V in C major (Am F C G): the classic emotional pop loop.
        "chords": [(57, [57, 60, 64]), (53, [53, 57, 60]), (48, [55, 60, 64]), (55, [55, 59, 62])],
        "hook": [76, 76, 74, 72, 74, None, 72, 69, 72, 74, 76, None, 79, 76, 74, 72],
    },
    {
        "id": "glitter_runway",
        "file": "glitter_runway_120bpm.ogg",
        "bpm": 120.0,
        "seed": 2027,
        # IV - V - iii - vi in C major (F G Em Am): a brighter, rising loop.
        "chords": [(53, [53, 57, 60]), (55, [55, 59, 62]), (52, [52, 55, 59]), (57, [57, 60, 64])],
        "hook": [72, 74, 76, None, 76, 74, 72, 69, 67, 69, 71, None, 72, 71, 69, 67],
    },
    {
        "id": "sugar_rush_loop",
        "file": "sugar_rush_132bpm.ogg",
        "bpm": 132.0,
        "seed": 2028,
        # D - A - Bm - G: fast, bouncy loop.
        "chords": [(50, [50, 54, 57]), (57, [57, 61, 64]), (59, [59, 62, 66]), (55, [55, 59, 62])],
        "hook": [74, 76, 78, 81, 79, 78, 76, None, 74, 73, 74, 76, 78, None, 79, 76],
    },
    {
        "id": "midnight_encore",
        "file": "midnight_encore_116bpm.ogg",
        "bpm": 116.0,
        "seed": 2029,
        # Am - G - F - E: a slower, darker loop with a major-third lift at the end.
        "chords": [(57, [57, 60, 64]), (55, [55, 59, 62]), (53, [53, 57, 60]), (52, [52, 56, 59])],
        "hook": [76, 74, 72, 69, 72, 74, 76, None, 77, 76, 74, 72, 71, None, 69, 68],
    },
    {
        "id": "lucky_charm_beat",
        "file": "lucky_charm_126bpm.ogg",
        "bpm": 126.0,
        "seed": 2030,
        # C - Am - F - G: the friendliest loop, with a wide lead.
        "chords": [(48, [48, 52, 55]), (57, [57, 60, 64]), (53, [53, 57, 60]), (55, [55, 59, 62])],
        "hook": [79, 76, 72, 76, 79, 81, 79, None, 77, 76, 74, 72, 74, None, 71, 74],
    },
]
DEFAULT_TRACK = "neon_hearts"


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


def render(track: dict) -> np.ndarray:
    beat_len = 60.0 / track["bpm"]
    bar_len = beat_len * 4
    chords, hook = track["chords"], track["hook"]
    rng = np.random.default_rng(track["seed"])
    total_bars = sum(b for _, b in SECTIONS)
    buf = np.zeros(int((total_bars * bar_len + 2.0) * RATE))
    k, c = kick(), clap(rng)
    bar = 0
    for name, bars in SECTIONS:
        for local in range(bars):
            t0 = bar * bar_len
            root, chord = chords[bar % 4]
            drums = name != "intro" or local >= 2
            full = name in ("chorus", "pre")
            # Drums: four-on-the-floor kick, clap on 2 and 4, off-beat hats.
            for beat in range(4):
                tb = t0 + beat * beat_len
                if name != "outro" or local < 3:
                    add(buf, tb, k, 0.9)
                if drums and beat in (1, 3):
                    add(buf, tb, c, 0.45)
                if drums:
                    add(buf, tb + beat_len / 2, hat(rng), 0.22)
                    if full:
                        add(buf, tb, hat(rng, 0.03), 0.12)
            if name == "pre":  # snare build-up on 16ths in the last bar
                if local == bars - 1:
                    for s in range(16):
                        add(buf, t0 + s * beat_len / 4, c, 0.15 + 0.02 * s)
            # Bass: off-beat 8ths on the chord root.
            if name != "intro":
                for e in range(8):
                    note = saw(midi_hz(root - 12), beat_len / 2 * 0.9, 6) * env(int(beat_len / 2 * 0.9 * RATE), 0.005, 0.12)
                    add(buf, t0 + e * beat_len / 2, note, 0.28 if e % 2 else 0.18)
            # Chords: soft pad in verses, bright off-beat stabs in choruses.
            if full:
                for beat in range(4):
                    stab = sum(saw(midi_hz(n + 12), beat_len * 0.4, 10) for n in chord)
                    add(buf, t0 + beat * beat_len + beat_len / 2, stab * env(len(stab), 0.003, 0.09), 0.09)
            elif name in ("verse", "intro", "outro"):
                pad = sum(saw(midi_hz(n), bar_len, 4) for n in chord)
                pad *= np.clip(np.arange(len(pad)) / (0.3 * RATE), 0, 1) * np.clip((len(pad) - np.arange(len(pad))) / (0.2 * RATE), 0, 1)
                add(buf, t0, pad, 0.045)
            # Lead hook in choruses.
            if name == "chorus":
                for i in range(8):
                    n = hook[(local % 2) * 8 + i]
                    if n is not None:
                        lead = square(midi_hz(n), beat_len / 2 * 0.95) * env(int(beat_len / 2 * 0.95 * RATE), 0.01, 0.35)
                        add(buf, t0 + i * beat_len / 2, lead, 0.11)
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


def write_ogg(out: Path, samples: np.ndarray) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    if not shutil.which("ffmpeg"):
        wav = out.with_suffix(".wav")
        write_wav(wav, samples)
        print(f"ffmpeg not found; wrote {wav} instead (update data/songs.json)")
        return
    tmp = out.with_suffix(".tmp.wav")
    write_wav(tmp, samples)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", str(tmp), "-c:a", "libvorbis", "-q:a", "5", str(out)], check=True)
    tmp.unlink()
    print(f"wrote {out} ({len(samples) / RATE:.1f}s, {out.stat().st_size // 1024} KB)")


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--track", default=DEFAULT_TRACK, choices=[t["id"] for t in TRACKS])
    parser.add_argument("--all", action="store_true", help="render every track into assets/music/")
    parser.add_argument("--out", help="output file for one track (default: assets/music/<file>)")
    parser.add_argument("--wav", help="write an uncompressed WAV here instead of OGG")
    args = parser.parse_args()
    if args.all:
        for track in TRACKS:
            write_ogg(root / "assets/music" / track["file"], render(track))
        return 0
    track = next(t for t in TRACKS if t["id"] == args.track)
    samples = render(track)
    if args.wav:
        write_wav(Path(args.wav), samples)
        print(f"wrote {args.wav} ({len(samples) / RATE:.1f}s)")
        return 0
    out = Path(args.out) if args.out else root / "assets/music" / track["file"]
    write_ogg(out, samples)
    return 0


if __name__ == "__main__":
    sys.exit(main())
