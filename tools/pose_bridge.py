#!/usr/bin/env python3
"""Webcam -> MediaPipe Pose -> Idol Dance Battle (UDP), for testing on a PC.

Lets you play and tune the game with your real body on a computer, before the Android
plugin is built. Sends the same 16 body joints as the phone (no face, no fingers).

    pip install mediapipe opencv-python
    python3 tools/pose_bridge.py --show          # webcam 0, preview window
    python3 tools/pose_bridge.py --fake          # no webcam: a synthetic dancer (tests the pipe)

Then run the game in Godot; with "Pose source: Auto" it switches to the bridge as soon as
packets arrive (UDP 127.0.0.1:4242).

Pose packet (UTF-8 JSON): {"t": seconds, "aspect": width/height, "p": [x, y, visibility] * 16}
x is mirrored ("mirror view": your left on the left of the screen), x/y normalised 0..1.

Camera images for the game's camera view (Settings > Camera view) go to UDP 4243: one JPEG
per datagram after a 5-byte header, b"IDBC" + flags (bit 0: generated test picture). Images
are NOT mirrored (the game flips them). They only go to the game on this computer; nothing
is saved. --preview-size 0 turns them off. --fake sends a drawn test picture (needs
opencv-python and numpy), which the game labels TEST CAMERA, never LIVE.
"""
from __future__ import annotations

import argparse
import json
import math
import socket
import sys
import time
import urllib.request
from pathlib import Path

# MediaPipe Pose landmark indices kept by the game, in Body.Joint order. Body only.
# Must match MEDIAPIPE_INDEX in scripts/core/body.gd and BODY_LANDMARKS in IdolPosePlugin.kt.
BODY_LANDMARKS = [11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32]

MODEL_URL = ("https://storage.googleapis.com/mediapipe-models/pose_landmarker/"
             "pose_landmarker_{v}/float16/latest/pose_landmarker_{v}.task")
BONES = [(0, 1), (0, 2), (2, 4), (1, 3), (3, 5), (0, 6), (1, 7), (6, 7), (6, 8), (8, 10), (10, 14),
         (7, 9), (9, 11), (11, 15), (10, 12), (11, 13)]

PREVIEW_MAGIC = b"IDBC"
FLAG_SYNTHETIC = 1
MAX_DATAGRAM = 60000  # Safely under the 65507-byte UDP limit.
JPEG_QUALITIES = (80, 65, 50, 35, 20)
FAKE_ASPECT = 0.75  # The fake camera is portrait 3:4, like a phone held upright.


def make_packet(t: float, aspect: float, points: list[tuple[float, float, float]]) -> bytes:
    if len(points) != len(BODY_LANDMARKS):
        raise ValueError("need 16 joints")
    flat: list[float] = []
    for x, y, v in points:
        flat += [round(x, 5), round(y, 5), round(v, 3)]
    return json.dumps({"t": round(t, 4), "aspect": round(aspect, 5), "p": flat}).encode()


def fake_points(t: float) -> list[tuple[float, float, float]]:
    """A simple synthetic dancer (arms wave, knees bounce) in mirror-view coordinates."""
    cx, hip_y, unit = 0.5, 0.56, 0.2
    bounce = 0.01 * abs(math.sin(t * math.pi * 128 / 60))
    sh_y, hip_y = hip_y - unit + bounce, hip_y + bounce
    arm = math.sin(t * 2.0)
    pts = {
        "ls": (cx - 0.11, sh_y), "rs": (cx + 0.11, sh_y), "lh": (cx - 0.06, hip_y), "rh": (cx + 0.06, hip_y),
    }
    pts["le"] = (pts["ls"][0] - 0.12, sh_y - 0.08 * arm)
    pts["re"] = (pts["rs"][0] + 0.12, sh_y + 0.08 * arm)
    pts["lw"] = (pts["le"][0] - 0.02, pts["le"][1] - 0.12)
    pts["rw"] = (pts["re"][0] + 0.02, pts["re"][1] - 0.12)
    pts["lk"] = (pts["lh"][0] - 0.01, hip_y + 0.17)
    pts["rk"] = (pts["rh"][0] + 0.01, hip_y + 0.17)
    pts["la"] = (pts["lk"][0], hip_y + 0.34)
    pts["ra"] = (pts["rk"][0], hip_y + 0.34)
    pts["lheel"] = (pts["la"][0] + 0.01, hip_y + 0.355)
    pts["rheel"] = (pts["ra"][0] - 0.01, hip_y + 0.355)
    pts["lt"] = (pts["la"][0] - 0.03, hip_y + 0.36)
    pts["rt"] = (pts["ra"][0] + 0.03, hip_y + 0.36)
    order = ["ls", "rs", "le", "re", "lw", "rw", "lh", "rh", "lk", "rk", "la", "ra", "lheel", "rheel", "lt", "rt"]
    return [(pts[k][0], pts[k][1], 0.99) for k in order]


def make_preview_packet(jpeg: bytes, synthetic: bool) -> bytes:
    return PREVIEW_MAGIC + bytes([FLAG_SYNTHETIC if synthetic else 0]) + jpeg


def encode_preview(frame, longest_side: int, synthetic: bool = False) -> bytes | None:
    """BGR image -> preview datagram: scaled so its longest side is at most longest_side,
    JPEG quality lowered until it fits in one datagram. None if it never fits."""
    import cv2

    h, w = frame.shape[:2]
    scale = min(1.0, longest_side / max(w, h))
    if scale < 1.0:
        frame = cv2.resize(frame, (max(1, round(w * scale)), max(1, round(h * scale))), interpolation=cv2.INTER_AREA)
    for quality in JPEG_QUALITIES:
        ok, buf = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, quality])
        if ok and len(buf) + len(PREVIEW_MAGIC) + 1 <= MAX_DATAGRAM:
            return make_preview_packet(buf.tobytes(), synthetic)
    return None


def draw_fake_camera(points: list[tuple[float, float, float]], height: int = 640):
    """A camera-like test picture of the fake dancer, in raw (un-mirrored) camera coordinates,
    so the game's mirror flip puts the figure exactly under the skeleton it draws."""
    import cv2
    import numpy as np

    width = round(height * FAKE_ASPECT)
    ramp = np.linspace(0.0, 1.0, height, dtype=np.float32)[:, None, None]
    img = (np.array([60, 40, 30], np.float32) * (1.0 - ramp) + np.array([30, 25, 20], np.float32) * ramp)
    img = np.ascontiguousarray(np.broadcast_to(img, (height, width, 3)).astype(np.uint8))
    for i, line in enumerate(["TEST PICTURE", "not a real camera"]):
        cv2.putText(img, line, (24, 48 + 34 * i), cv2.FONT_HERSHEY_SIMPLEX, 0.9 - 0.25 * i, (230, 230, 230), 2,
                    cv2.LINE_AA)
    img = cv2.flip(img, 1)  # Pre-mirror the text: the game flips the picture back.
    raw = [(int((1.0 - x) * width), int(y * height)) for x, y, _v in points]
    for a, b in BONES:
        cv2.line(img, raw[a], raw[b], (90, 200, 255), 14, cv2.LINE_AA)  # A thick orange "body".
    for x, y in raw:
        cv2.circle(img, (x, y), 9, (255, 255, 255), -1, cv2.LINE_AA)
    return img


def ensure_model(variant: str) -> Path:
    path = Path(__file__).resolve().parent / f"pose_landmarker_{variant}.task"
    if not path.exists():
        url = MODEL_URL.format(v=variant)
        print(f"Downloading {url}")
        urllib.request.urlretrieve(url, path)
    return path


def run_fake(sock: socket.socket, addr: tuple[str, int], fps: float, seconds: float = 0.0,
             preview_addr: tuple[str, int] | None = None, preview_size: int = 0) -> None:
    if preview_size > 0:
        try:
            import cv2  # noqa: F401
            import numpy  # noqa: F401
        except ImportError:
            print("No test picture for the camera view: pip install opencv-python numpy")
            preview_size = 0
    print(f"Sending a synthetic dancer to {addr[0]}:{addr[1]} at {fps:.0f} fps (Ctrl+C to stop)")
    start = time.monotonic()
    while seconds <= 0.0 or time.monotonic() - start < seconds:
        t = time.monotonic() - start
        points = fake_points(t)
        sock.sendto(make_packet(t, FAKE_ASPECT, points), addr)
        if preview_size > 0 and preview_addr is not None:
            packet = encode_preview(draw_fake_camera(points), preview_size, synthetic=True)
            if packet is not None:
                sock.sendto(packet, preview_addr)
        time.sleep(1.0 / fps)


def run_camera(sock: socket.socket, addr: tuple[str, int], camera: int, variant: str, show: bool,
               preview_addr: tuple[str, int] | None = None, preview_size: int = 0) -> None:
    try:
        import cv2
        import mediapipe as mp
        from mediapipe.tasks import python as mp_python
        from mediapipe.tasks.python import vision
    except ImportError:
        sys.exit("Install the dependencies first: pip install mediapipe opencv-python")

    options = vision.PoseLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=str(ensure_model(variant))),
        running_mode=vision.RunningMode.VIDEO,
        num_poses=1,
        min_pose_detection_confidence=0.5,
        min_pose_presence_confidence=0.5,
        min_tracking_confidence=0.5,
    )
    cap = cv2.VideoCapture(camera)
    if not cap.isOpened():
        sys.exit(f"Could not open webcam {camera}")
    print(f"Webcam {camera} -> {addr[0]}:{addr[1]}. Step back so your whole body is visible. Esc/q to quit.")
    start = time.monotonic()
    last_ms = -1
    with vision.PoseLandmarker.create_from_options(options) as landmarker:
        while True:
            ok, frame = cap.read()
            if not ok:
                break
            h, w = frame.shape[:2]
            # Detect on the un-mirrored image so left/right labels are anatomically correct.
            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            ms = max(int((time.monotonic() - start) * 1000), last_ms + 1)
            last_ms = ms
            result = landmarker.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb), ms)
            points = [(0.0, 0.0, 0.0)] * len(BODY_LANDMARKS)
            if result.pose_landmarks:
                lms = result.pose_landmarks[0]
                points = [(1.0 - lms[i].x, lms[i].y, float(lms[i].visibility or 0.0)) for i in BODY_LANDMARKS]
            sock.sendto(make_packet(ms / 1000.0, w / h, points), addr)
            if preview_size > 0 and preview_addr is not None:
                packet = encode_preview(frame, preview_size)  # Raw, un-mirrored frame.
                if packet is not None:
                    sock.sendto(packet, preview_addr)
            if show:
                view = cv2.flip(frame, 1)
                for a, b in BONES:
                    if points[a][2] > 0.5 and points[b][2] > 0.5:
                        pa = (int(points[a][0] * w), int(points[a][1] * h))
                        pb = (int(points[b][0] * w), int(points[b][1] * h))
                        cv2.line(view, pa, pb, (180, 90, 255), 4)
                cv2.imshow("Idol Dance Battle - pose bridge (mirror view)", view)
                if cv2.waitKey(1) & 0xFF in (27, ord("q")):
                    break
    cap.release()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=4242)
    parser.add_argument("--camera", type=int, default=0)
    parser.add_argument("--model", choices=["lite", "full", "heavy"], default="full")
    parser.add_argument("--show", action="store_true", help="show a mirrored preview with the skeleton")
    parser.add_argument("--fake", action="store_true", help="send a synthetic dancer instead of using a webcam")
    parser.add_argument("--fps", type=float, default=30.0, help="packet rate for --fake")
    parser.add_argument("--seconds", type=float, default=0.0, help="stop --fake after this many seconds")
    parser.add_argument("--preview-port", type=int, default=4243, help="UDP port for camera images")
    parser.add_argument("--preview-size", type=int, default=640,
                        help="longest side of the camera images sent to the game (0 = send none)")
    args = parser.parse_args()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    addr = (args.host, args.port)
    preview_addr = (args.host, args.preview_port)
    try:
        if args.fake:
            run_fake(sock, addr, args.fps, args.seconds, preview_addr, args.preview_size)
        else:
            run_camera(sock, addr, args.camera, args.model, args.show, preview_addr, args.preview_size)
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
