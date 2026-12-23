#!/usr/bin/env python3
"""Open every screen at real phone sizes (1080x2340 first), in every language, and report
what doesn't fit.

  L001  a control reaches outside the screen
  L002  a button, slider or text field is too small for a finger                     (warning)
  L003  text that doesn't fit its button or label
  L004  controls cover each other
  L005  the check itself failed

Usage (needs Godot):
    python3 tools/validate_screens.py [PROJECT_DIR] --godot PATH [--json] [--strict] [--verbose]
Exit code: 0 = no errors (warnings allowed unless --strict), 1 = errors found.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apk_tools import add_common_args, finish, open_project  # noqa: E402
from godot_files import Report  # noqa: E402
from validate_project import _error_blocks, _run, find_godot  # noqa: E402

KINDS = {"off_screen": ("L001", "outside the screen"), "too_small": ("L002", "too small"),
         "text_cut": ("L003", "text doesn't fit"), "overlap": ("L004", "overlap")}


def check_screens(godot: str, root: Path, report: Report) -> None:
    code, out = _run([godot, "--headless", "--path", str(root), "-s", "res://tools/layout_check.gd"], root, 180)
    for line in out.splitlines():
        if line.startswith("LAYOUT_FAIL "):
            _, scene, size, kind, node, message = line.split(" ", 5)
            rule, text = KINDS[kind]
            add = report.warning if rule == "L002" else report.error
            add(rule, f"scenes/{scene}.tscn", 0, f"{size}: {node} {text}: {message}")
    for block in _error_blocks(out):
        report.error("L005", "", 0, block)
    done = re.search(r"LAYOUT_DONE controls=(\d+)", out)
    if not done or int(done.group(1)) == 0:
        report.error("L005", "tools/layout_check.gd", 0, f"the layout check didn't finish (exit {code})")
    else:
        report.info("L000", "", 0, f"{done.group(1)} controls checked")


def main(argv: Optional[list[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_common_args(ap)
    ap.add_argument("--godot", help="Godot 4 binary (or set GODOT)")
    args = ap.parse_args(argv)
    project, report = open_project(args.project), Report()
    godot = find_godot(args.godot)
    if godot:
        check_screens(godot, project.root, report)
    else:
        report.error("L005", "", 0, "Godot binary not found: pass --godot PATH or set GODOT")
    return finish(report, "validate_screens", args)


if __name__ == "__main__":
    sys.exit(main())
