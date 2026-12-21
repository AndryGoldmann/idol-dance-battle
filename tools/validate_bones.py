#!/usr/bin/env python3
"""Make sure bones don't glitch: pose data, dance files, and the real tracking code.

  B001  body tables (scripts/core/body.gd): wrong length, a bone without joints, left/right pairs
        that don't match, joints not in left-right order
  B002  poses.json: impossible limb (elbow or knee folded completely, foot backwards), pose nobody
        can score because too few bones are used
  B003  poses that look the same to the scoring                                       (warning)
  B004  dance file (*.dance.json): wrong format, joint order or frame size
  B005  dance file: broken numbers, or time that runs backwards
  B006  dance file: bones that jump, swap sides or vanish (the game repairs short ones) (warning)
  B010  --godot: the game's real tracking code fails a glitch test (tools/bone_check.gd): broken
        packets, camera jitter, limbs leaving the picture, camera switch, slow phone ...
  B011  --godot with --apk: the same tests on the scripts inside the exported APK

Usage:
    python3 tools/validate_bones.py [PROJECT_DIR] [--dance my.dance.json ...]
                                    [--godot PATH] [--apk game.apk] [--json] [--strict] [--verbose]
Exit code: 0 = no errors (warnings allowed unless --strict), 1 = errors found.
"""
from __future__ import annotations

import argparse
import json
import math
import re
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apk_tools import Apk, add_common_args, finish, open_apk, open_project  # noqa: E402
from godot_files import GodotProject, Report  # noqa: E402
from validate_project import _error_blocks, _run, find_godot  # noqa: E402

BODY = "scripts/core/body.gd"
JOINT_PAIRS = [("l_upper_arm", "l_forearm", "elbow"), ("r_upper_arm", "r_forearm", "elbow"),
               ("l_thigh", "l_shin", "knee"), ("r_thigh", "r_shin", "knee")]
SAME_POSE = 12.0      # Mean bone angle (degrees) under which two poses look alike.
JUMP = 0.5            # Joint move between two frames, in torso lengths per 1/30 s.
SEEN = 0.3


def angle_diff(a: float, b: float) -> float:
    return abs((a - b + 180.0) % 360.0 - 180.0)


def check_body(project: GodotProject, report: Report) -> None:
    text = project.read(BODY)

    def items(name: str) -> list[str]:
        m = re.search(rf"^(?:const {name}[^=\n]*=\s*\[|enum {name}\s*\{{)(.*?)[\]}}]", text, re.S | re.M)
        return [x.strip().split(".")[-1].strip('"') for x in m.group(1).split(",") if x.strip()] if m else []

    joints, bones = items("Joint"), items("Bone")
    if not joints or not bones:
        report.error("B001", BODY, 0, "Joint or Bone list not found")
        return
    for name in ("BONE_KEYS", "BONE_START", "BONE_END", "MIRROR_BONE", "BONE_WEIGHT", "BONE_LIMB", "STANDING_ANGLES"):
        if len(items(name)) != len(bones):
            report.error("B001", BODY, 0, f"{name} has {len(items(name))} entries for {len(bones)} bones")
    if len(items("MEDIAPIPE_INDEX")) != len(joints):
        report.error("B001", BODY, 0, f"MEDIAPIPE_INDEX has {len(items('MEDIAPIPE_INDEX'))} entries for {len(joints)} joints")
    for i in range(0, len(joints) - 1, 2):
        if joints[i][:2] != "L_" or joints[i + 1] != "R_" + joints[i][2:]:
            report.error("B001", BODY, 0, f"joints must alternate left, right: {joints[i]}, {joints[i + 1]}")
    if [b.lower() for b in bones] != items("BONE_KEYS"):
        report.error("B001", BODY, 0, "BONE_KEYS isn't in the same order as Bone")
    swap = lambda n: {"L_": "R_", "R_": "L_"}.get(n[:2], n[:2]) + n[2:]
    for table, count in (("BONE_START", len(joints)), ("BONE_END", len(joints))):
        for b, j in zip(bones, items(table)):
            if b != "TORSO" and (j not in joints or j[:2] != b[:2]):
                report.error("B001", BODY, 0, f"{table}: {b} is attached to {j}")
    for b, m in zip(bones, items("MIRROR_BONE")):
        if m != (b if b == "TORSO" else swap(b)):
            report.error("B001", BODY, 0, f"MIRROR_BONE: {b} mirrors to {m}")


def check_poses(project: GodotProject, report: Report) -> int:
    rel = project.rules.get("pose_data", "data/poses.json")
    try:
        poses = json.loads(project.read(rel))["poses"]
    except (json.JSONDecodeError, KeyError, TypeError):
        report.error("B002", rel, 0, "can't read the poses")
        return 0
    good = []
    for p in poses:
        bones = {k: v for k, v in p.get("bones", {}).items() if isinstance(v, (int, float)) and math.isfinite(v)}
        pid = p.get("id", "?")
        if len(bones) != len(p.get("bones", {})):
            report.error("B002", rel, 0, f'pose "{pid}": an angle isn\'t a number')
        if sum(1 for b in bones if not b.endswith("foot")) < 3:
            report.error("B002", rel, 0, f'pose "{pid}": fewer than 3 bones to score')
        for upper, lower, joint in JOINT_PAIRS:
            if upper in bones and lower in bones and angle_diff(bones[upper], bones[lower]) > 172.0:
                report.error("B002", rel, 0, f'pose "{pid}": {upper[0]} {joint} is folded flat, so the camera can\'t see it')
        for side in "lr":
            if angle_diff(bones.get(f"{side}_thigh", 180.0), 180.0) > 150.0:
                report.error("B002", rel, 0, f'pose "{pid}": {side}_thigh points straight up')
        good.append((pid, bones))
    for i, (a, ba) in enumerate(good):
        for b, bb in good[i + 1:]:
            if set(ba) == set(bb) and ba:
                diffs = [angle_diff(ba[k], bb[k]) for k in ba]
                if sum(diffs) / len(diffs) < SAME_POSE / 2 and max(diffs) < SAME_POSE * 1.5:
                    report.warning("B003", rel, 0, f'poses "{a}" and "{b}" look the same to the scoring')
    return len(good)


def check_dance(path: Path, project: GodotProject, report: Report) -> None:
    name = path.name
    try:
        d = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        report.error("B004", name, 0, f"can't read it: {e}")
        return
    if not isinstance(d, dict) or d.get("format") != "idol-dance":
        report.error("B004", name, 0, 'not a dance file ("format" must be "idol-dance")')
        return
    if d.get("version") != 1:
        report.error("B004", name, 0, f"unknown version {d.get('version')!r}")
    track, chart = d.get("track"), d.get("chart")
    if not isinstance(track, dict):
        if not isinstance(chart, dict) or not chart.get("moves"):
            report.error("B004", name, 0, "neither bones nor pose cards inside")
        return
    m = re.search(r"enum Joint\s*\{(.*?)\}", project.read(BODY), re.S)
    order = re.findall(r"\b([LR]_\w+)", m.group(1)) if m else track.get("joints")
    if track.get("joints") != order:
        report.error("B004", name, 0, "joints aren't in the game's order")
        return
    frames = track.get("frames")
    size = 2 + 3 * len(order)
    if not isinstance(frames, list) or len(frames) < 2:
        report.error("B004", name, 0, "no bone frames")
        return
    bad_size = sum(1 for f in frames if not isinstance(f, list) or len(f) != size)
    if bad_size:
        report.error("B004", name, 0, f"{bad_size} of {len(frames)} frames don't have {size} numbers")
        return
    broken = [i for i, f in enumerate(frames) if not all(
        isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) for v in f)]
    if broken:
        report.error("B005", name, 0, f"{len(broken)} frames contain broken numbers (first: frame {broken[0]})")
        return
    back = [i for i in range(1, len(frames)) if frames[i][0] <= frames[i - 1][0]]
    if back:
        report.error("B005", name, 0, f"time runs backwards or stands still at {len(back)} frames (first: frame {back[0]})")
    if any(not 0.2 <= f[1] <= 5.0 for f in frames):
        report.error("B005", name, 0, "picture shape (aspect) out of range")

    def pt(f, j):
        return f[2 + j * 3] * f[1], f[3 + j * 3]
    jumps = swaps = 0
    first = None
    for a, b in zip(frames, frames[1:]):
        dt = b[0] - a[0]
        if not 0 < dt < 0.3 or a[1] != b[1]:
            continue
        torso = max(math.dist([(p + q) / 2 for p, q in zip(pt(a, 0), pt(a, 1))],
                              [(p + q) / 2 for p, q in zip(pt(a, 6), pt(a, 7))]), 0.05)
        limit = JUMP * torso * max(dt * 30.0, 1.0)
        moved = [j for j in range(len(order)) if a[4 + j * 3] >= SEEN and b[4 + j * 3] >= SEEN
                 and math.dist(pt(a, j), pt(b, j)) > limit]
        if moved:
            jumps += 1
            first = first if first is not None else (b[0], order[moved[0]])
        side = lambda f, j: pt(f, j)[0] - pt(f, j + 1)[0]
        if all(side(a, j) * side(b, j) < 0 and abs(side(a, j)) > torso * 0.3 and abs(side(b, j)) > torso * 0.3 for j in (0, 6)):
            swaps += 1
    hidden = sum(1 for f in frames if sum(f[4 + j * 3] >= SEEN for j in range(len(order))) < 10)
    if jumps:
        report.warning("B006", name, 0, f"bones jump at {jumps} of {len(frames)} frames (first: {first[1]} at {first[0]:.1f} s)")
    if swaps:
        report.warning("B006", name, 0, f"left and right trade places {swaps} time(s)")
    if hidden > len(frames) * 0.2:
        report.warning("B006", name, 0, f"most of the body is hidden in {100 * hidden // len(frames)}% of the frames")
    report.info("B004", name, 0, f"{len(frames)} frames, {frames[-1][0] - frames[0][0]:.0f} s")


def run_bone_check(godot: str, root: Path, code: str, report: Report) -> None:
    exit_code, out = _run([godot, "--headless", "--path", str(root), "-s", "res://tools/bone_check.gd"], root, 120)
    done = re.search(r"BONE_CHECK_DONE scenarios=(\d+) failures=(\d+)", out)
    failed = False
    for line in out.splitlines():
        if line.startswith("BONE_CHECK_FAIL "):
            failed = True
            _, scenario, msg = line.split(" ", 2)
            report.error(code, "tools/bone_check.gd", 0, f"{scenario}: {msg}")
    for block in _error_blocks(out):
        failed = True
        report.error(code, "tools/bone_check.gd", 0, block)
    if not done:
        report.error(code, "tools/bone_check.gd", 0, f"the glitch tests didn't finish (exit {exit_code})")
    elif not failed:
        report.info(code, "tools/bone_check.gd", 0, f"{done.group(1)} glitch tests passed")


def check_apk_bones(godot: str, project: GodotProject, apk: Apk, report: Report) -> None:
    with tempfile.TemporaryDirectory(prefix="idb_apk_") as tmp:
        root = Path(tmp)
        if apk.extract_assets(root) == 0 or not (root / "project.binary").exists():
            report.error("B011", apk.path.name, 0, "no Godot project inside the APK")
            return
        (root / "tools").mkdir(exist_ok=True)
        shutil.copy(project.root / "tools" / "bone_check.gd", root / "tools" / "bone_check.gd")
        run_bone_check(godot, root, "B011", report)


def main(argv: Optional[list[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_common_args(ap)
    ap.add_argument("--dance", nargs="*", default=[], help="dance files to check")
    ap.add_argument("--godot", help="Godot 4 binary (or set GODOT): run the glitch tests on the real tracking code")
    ap.add_argument("--apk", help="also run the glitch tests on the scripts inside an exported APK")
    args = ap.parse_args(argv)
    project, report = open_project(args.project), Report()
    check_body(project, report)
    n = check_poses(project, report)
    report.info("B002", "", 0, f"{n} poses checked")
    files = [Path(p) for p in args.dance] + [project.root / f for f in project.files_with_ext(".dance.json")]
    for path in files:
        check_dance(path, project, report)
    godot = find_godot(args.godot)
    if godot:
        run_bone_check(godot, project.root, "B010", report)
    elif args.godot or args.apk:
        report.error("B010", "", 0, "Godot binary not found: pass --godot PATH or set GODOT")
    else:
        report.info("B010", "", 0, "glitch tests skipped (no Godot binary; pass --godot PATH)")
    apk = open_apk(args.apk, report, "B011")
    if apk and godot:
        check_apk_bones(godot, project, apk, report)
    return finish(report, "validate_bones", args)


if __name__ == "__main__":
    sys.exit(main())
