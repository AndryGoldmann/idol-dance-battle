#!/usr/bin/env python3
"""Turn a dance video into a dance file (bones) and a music file for Idol Dance Battle, on a PC.

The game does this by itself on Android (Dance Maker > From video). This tool is for PCs, and
for preparing dances to copy to a phone.

    pip install mediapipe opencv-python        # and ffmpeg for the music
    python3 tools/video_to_dance.py my_dance.mp4
    -> my_dance.dance.json   the dancer's bones: Dance Maker > Import dance
    -> my_dance.ogg          the music: Song select > Import

Use a video with ONE dancer, seen from head to toe. The dance keeps the dancer's real left and
right, like the live camera; add --mirrored if the video was already flipped ("mirrored" dance
practice videos), or use Flip L/R in the game. Only use videos you have the right to use.

Everything runs on this computer; nothing is uploaded.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from pose_bridge import BODY_LANDMARKS, ensure_model  # noqa: E402

FORMAT = "idol-dance"
VERSION = 1
FPS = 15.0  # BoneTrack.FPS in the game.
JOINTS = ["L_SHOULDER", "R_SHOULDER", "L_ELBOW", "R_ELBOW", "L_WRIST", "R_WRIST", "L_HIP", "R_HIP",
          "L_KNEE", "R_KNEE", "L_ANKLE", "R_ANKLE", "L_HEEL", "R_HEEL", "L_TOE", "R_TOE"]
# Joint that trades places with each joint when left and right swap.
SWAP = [i ^ 1 for i in range(len(JOINTS))]


def frame_row(t: float, aspect: float, landmarks, mirrored: bool) -> list[float]:
    """[seconds, aspect, x, y, visibility, ...] in the game's mirror view."""
    points = [(landmarks[i].x, landmarks[i].y, landmarks[i].visibility or 0.0) for i in BODY_LANDMARKS]
    if mirrored:  # The picture is flipped already: keep x, but the model's left is really right.
        points = [points[SWAP[j]] for j in range(len(points))]
    else:
        points = [(1.0 - x, y, v) for x, y, v in points]
    row = [round(t, 3), round(aspect, 4)]
    for x, y, v in points:
        row += [round(x, 4), round(y, 4), round(v, 2)]
    return row


def stream_start(video: Path, kind: str) -> float | None:
    """Start time (seconds) of the first audio ("a") or video ("v") stream; None if there is none."""
    if shutil.which("ffprobe") is None:
        return 0.0
    out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", f"{kind}:0", "-show_entries",
                          "stream=start_time", "-of", "csv=p=0", str(video)], capture_output=True, text=True)
    text = out.stdout.strip().split("\n")[0].strip(",")
    if not text:
        return None
    try:
        return float(text)
    except ValueError:
        return 0.0


def extract_music(video: Path, out: Path) -> bool:
    result = subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(video), "-vn", "-ac", "2", "-c:a", "libvorbis",
                             "-q:a", "5", str(out)], capture_output=True, text=True)
    if result.returncode != 0:
        print(f"Couldn't get the music: {result.stderr.strip()}", file=sys.stderr)
        out.unlink(missing_ok=True)
        return False
    return True


def track_video(video: Path, model: Path, shift: float, mirrored: bool) -> tuple[list[list[float]], int]:
    import cv2
    import mediapipe as mp
    from mediapipe.tasks.python import BaseOptions, vision

    cap = cv2.VideoCapture(str(video))
    if not cap.isOpened():
        raise SystemExit(f"Can't open {video}")
    total = cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0
    rows: list[list[float]] = []
    seen = 0
    options = vision.PoseLandmarkerOptions(base_options=BaseOptions(model_asset_path=str(model)),
                                           running_mode=vision.RunningMode.VIDEO, num_poses=1)
    with vision.PoseLandmarker.create_from_options(options) as landmarker:
        next_t, last_ms, n = -1.0, -1, 0
        while True:
            t = cap.get(cv2.CAP_PROP_POS_MSEC) / 1000.0
            if not cap.grab():
                break
            n += 1
            if t < next_t:
                continue
            next_t = t + 1.0 / FPS - 0.005
            ok, image = cap.retrieve()
            if not ok:
                continue
            h, w = image.shape[:2]
            scale = 640.0 / max(h, w)
            if scale < 1.0:
                image = cv2.resize(image, (round(w * scale), round(h * scale)), interpolation=cv2.INTER_AREA)
            ms = max(int(t * 1000), last_ms + 1)
            last_ms = ms
            result = landmarker.detect_for_video(
                mp.Image(image_format=mp.ImageFormat.SRGB, data=cv2.cvtColor(image, cv2.COLOR_BGR2RGB)), ms)
            if result.pose_landmarks:
                rows.append(frame_row(t + shift, w / h, result.pose_landmarks[0], mirrored))
                seen += 1
            if n % 150 == 0 and total:
                print(f"  {100 * n / total:3.0f}%", flush=True)
    cap.release()
    return rows, seen


def dance_file(title: str, rows: list[list[float]]) -> dict:
    return {"format": FORMAT, "version": VERSION, "title": title,
            "track": {"title": title, "song_id": "", "bpm": 0.0, "offset": 0.0, "source": "video",
                      "joints": JOINTS, "frames": rows}}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("video", type=Path)
    ap.add_argument("--out", type=Path, help="output folder (default: next to the video)")
    ap.add_argument("--title", help="name of the dance (default: the video's file name)")
    ap.add_argument("--mirrored", action="store_true", help="the video is already mirrored (left and right flipped)")
    ap.add_argument("--no-music", action="store_true", help="only write the dance file")
    ap.add_argument("--model", choices=["lite", "full", "heavy"], default="full")
    args = ap.parse_args(argv)
    if not args.video.is_file():
        print(f"No such file: {args.video}", file=sys.stderr)
        return 2
    title = args.title or args.video.stem.replace("_", " ")
    out = args.out or args.video.parent
    out.mkdir(parents=True, exist_ok=True)
    base = re.sub(r'[\\/:*?"<>|]+', "_", args.video.stem)

    audio_start = stream_start(args.video, "a")
    shift = 0.0
    if not args.no_music and audio_start is not None:
        if shutil.which("ffmpeg") is None:
            print("ffmpeg isn't installed: skipping the music.", file=sys.stderr)
        elif extract_music(args.video, out / f"{base}.ogg"):
            print(f"Music: {out / (base + '.ogg')}")
        # Count time from the first sound, so bones and music line up.
        shift = (stream_start(args.video, "v") or 0.0) - audio_start
    elif audio_start is None:
        print("The video has no sound.")

    print("Tracking the dancer...")
    rows, seen = track_video(args.video, ensure_model(args.model), shift, args.mirrored)
    if seen < FPS:
        print("No dancer found. Use a video with one person, seen from head to toe.", file=sys.stderr)
        return 1
    path = out / f"{base}.dance.json"
    path.write_text(json.dumps(dance_file(title, rows), separators=(",", ":")), encoding="utf-8")
    print(f"Dance: {path} ({len(rows)} frames, {rows[-1][0] - rows[0][0]:.0f} s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
