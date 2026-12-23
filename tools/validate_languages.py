#!/usr/bin/env python3
"""Check the game's languages (data/translations.json) against its scenes, scripts and fonts.

  T001  a text isn't translated into every language
  T002  a text in a scene, script or poses.json isn't in translations.json
  T003  %d, %s ... differ between the English text and a translation (crashes or shows garbage)
  T004  a character that the language's font doesn't have (run tools/build_fonts.py)
  T005  a translation that no scene or script uses any more                         (warning)
  T006  text put together with % without tr(): it would stay in English
  T007  translations.json or a font is missing or broken
  T008  a web address got lost or changed in a translation

Usage:
    python3 tools/validate_languages.py [PROJECT_DIR] [--json] [--strict] [--verbose]
Add "# validate:ignore" at the end of a line whose text is meant to stay in English.
Exit code: 0 = no errors (warnings allowed unless --strict), 1 = errors found.
"""
from __future__ import annotations

import argparse
import json
import re
import struct
import sys
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apk_tools import add_common_args, finish, open_project  # noqa: E402
from godot_files import GodotProject, Report, parse_resource_text, string_value  # noqa: E402
from validate_scripts import code_lines  # noqa: E402

TABLE = "data/translations.json"
SPEC = re.compile(r"%[+\-0 ]*\d*(?:\.\d+)?[a-zA-Z%]")
URL = re.compile(r"https?://[\w./-]+")
STRING = r'"((?:[^"\\]|\\.)*)"'
SCENE_TEXT = {"text", "title", "placeholder_text", "tooltip_text", "suffix", "ok_button_text"}
# Lists whose texts are shown to the player.
LISTS = ("MODE_NAMES", "SNAP_NAMES", "SOURCE_NAMES", "CAMERA_VIEW_NAMES", "CAMERA_NOTES", "DIFFICULTY_NAMES",
         "LIMB_NAMES", "NUMBERED")
# Lines whose quoted texts are shown to the player.
SHOWN = re.compile(r'\.text = |_set_status\(|_show_judgment\(|_start_countdown\(|_show_video_text\(|\badd_item\("|'
                   r'message_box\.(?:tell|ask|wait)\(|_set_text\(')
RETURNED = re.compile(r'"(?:error|hint)":\s*' + STRING + r'|\["hint"\]\s*=\s*' + STRING)
TR = re.compile(r"\b(?:tr|I18n\.t)\(\s*" + STRING)
FORMATTED = re.compile(r"(?:\.text = |\"error\": |_set_status\(|lines\.append\(|placeholder_text = )" + STRING + r"\s*%")
WORD = re.compile(r"[A-Za-z]{2,}")


SIDES = [f"{side} {limb}" for side in ("left", "right") for limb in ("arm", "leg")]
# Everything PoseMatcher.correction_hint() and evaluate() can say about an arm or leg.
LIMB_HINTS = (["Can't see your body", "Stand up straight", "Lean left", "Lean right", "Step into the camera view"]
              + [f"Can't see your {s}" for s in SIDES] + [f"Lower {s}" for s in SIDES]
              + [f"{'Raise' if 'arm' in s else 'Lift'} {s}" for s in SIDES]
              + [f"{s.capitalize()} {how}" for s in SIDES for how in ("wider", "closer")])


def unescape(s: str) -> str:
    return s.replace("\\n", "\n").replace('\\"', '"').replace("\\t", "\t").replace("\\\\", "\\")


def font_characters(data: bytes) -> set[int]:
    """Characters in a TrueType/OpenType font (its cmap table, formats 4 and 12)."""
    tables = {data[12 + i * 16:16 + i * 16]: struct.unpack_from(">I", data, 20 + i * 16)[0]
              for i in range(struct.unpack_from(">H", data, 4)[0])}
    base = tables[b"cmap"]
    out: set[int] = set()
    for i in range(struct.unpack_from(">H", data, base + 2)[0]):
        p = base + struct.unpack_from(">I", data, base + 8 + i * 8)[0]
        kind = struct.unpack_from(">H", data, p)[0]
        if kind == 4:
            n = struct.unpack_from(">H", data, p + 6)[0] // 2
            ends = struct.unpack_from(f">{n}H", data, p + 14)
            starts = struct.unpack_from(f">{n}H", data, p + 16 + n * 2)
            for a, b in zip(starts, ends):
                out.update(range(a, b + 1))
        elif kind == 12:
            for g in range(struct.unpack_from(">I", data, p + 12)[0]):
                a, b, _ = struct.unpack_from(">III", data, p + 16 + g * 12)
                out.update(range(a, b + 1))
    out.discard(0xFFFF)
    return out


def specs(text: str) -> list[str]:
    return [s for s in SPEC.findall(text)]


def shown_texts(project: GodotProject) -> list[tuple[str, int, str]]:
    """(file, line, English text) of everything the player can read."""
    out: list[tuple[str, int, str]] = []
    for rel in project.files_with_ext(".tscn"):
        if rel.startswith(("addons/", "tests/", "tools/")):
            continue
        sections, _ = parse_resource_text(project.read(rel))
        code = project.read(rel[:-5] + ".gd")
        for s in sections:
            # Skip sample texts that the scene's script replaces at once.
            var = re.search(rf"var (\w+)[^\n=]*= %{re.escape(s.attrs.get('name', '?'))}\b", code)
            if var and re.search(rf"\b{var.group(1)}\.text = ", code):
                continue
            for key in SCENE_TEXT & set(s.props):
                out.append((rel, s.line, string_value(s.props[key]) or ""))
    for rel in project.files_with_ext(".gd"):
        if rel.startswith(("addons/", "tests/", "tools/")) or rel.endswith("debug_overlay.gd"):
            continue
        text = project.read(rel)
        for m in re.finditer(r"const (\w+)\s*(?::[^=\n]+)?:?=\s*\[(.*?)\]", text, re.S):
            if m.group(1) in LISTS:
                line = text.count("\n", 0, m.start()) + 1
                out += [(rel, line, unescape(t)) for t in re.findall(STRING, m.group(2))]
        for n, line in code_lines(text):
            out += [(rel, n, unescape(t)) for t in TR.findall(line)]
            if not rel.endswith("pose_matcher.gd"):  # Its hints are built from parts; see LIMB_HINTS.
                out += [(rel, n, unescape(a or b)) for a, b in RETURNED.findall(line)]
            if SHOWN.search(line):
                part = line[SHOWN.search(line).start():]
                part = re.sub(r'(?:ProjectSettings\.get_setting\(|\[|\.get\(|\.has\(|==\s*|!=\s*)' + STRING, "", part)  # Keys, comparisons.
                out += [(rel, n, unescape(t)) for t in re.findall(STRING, part)]
            if rel.endswith(("pose_frame.gd", "pose_matcher.gd")) and "return " in line:
                out += [(rel, n, unescape(t)) for t in re.findall(STRING, line) if not t.endswith(" ") and not t.startswith(" ")]
    if project.exists("scripts/core/pose_matcher.gd"):
        out += [("scripts/core/pose_matcher.gd", 0, t) for t in LIMB_HINTS]
    try:
        for p in json.loads(project.read("data/poses.json") or "{}").get("poses", []):
            out += [("data/poses.json", 0, p[k]) for k in ("name", "hint", "mirror_name", "mirror_hint") if p.get(k)]
    except json.JSONDecodeError:
        pass
    return out


def validate_languages(project: GodotProject, report: Report) -> None:
    try:
        data = json.loads(project.read(TABLE))
        languages = [l for l in data["languages"] if l["code"] != "en"]
        strings: dict[str, dict[str, str]] = data["strings"]
        keep = set(data.get("keep_english", []))
    except (json.JSONDecodeError, KeyError, TypeError) as e:
        report.error("T007", TABLE, 0, f"can't read it: {e!r}")
        return
    fonts: dict[str, set[int]] = {}
    for l in languages:
        if l.get("font"):
            path = project.root / project.res_to_rel(l["font"])
            try:
                fonts[l["code"]] = font_characters(path.read_bytes())
            except (OSError, KeyError, struct.error):
                report.error("T007", l["font"], 0, "font missing or broken (run tools/build_fonts.py)")
    missing: dict[str, set[str]] = {}
    for key, row in strings.items():
        for l in languages:
            code, text = l["code"], row.get(l["code"], "")
            short = key.replace("\n", " ")[:50]
            if not text.strip():
                report.error("T001", TABLE, 0, f'"{short}" has no {l["name"]} text')
                continue
            if specs(text) != specs(key):
                report.error("T003", TABLE, 0, f'"{short}" ({code}): {specs(text)} instead of {specs(key)}')
            if set(URL.findall(key)) != set(URL.findall(text)):
                report.error("T008", TABLE, 0, f'"{short}" ({code}): the web address is different')
            if code in fonts:
                missing.setdefault(code, set()).update(c for c in text if ord(c) > 0x2FF and ord(c) not in fonts[code])
            elif any(ord(c) > 0x2FF and c not in "–—‘’“”•…●★" for c in text):
                report.error("T004", TABLE, 0, f'"{short}" ({code}): unusual character and no font for this language')
    for l in data["languages"]:
        for code, chars in fonts.items():
            if l["code"] == code:
                missing.setdefault(code, set()).update(c for c in l["name"] if ord(c) > 0x2FF and ord(c) not in chars)
    for code, chars in missing.items():
        if chars:
            report.error("T004", TABLE, 0, f"{code}: the font lacks {''.join(sorted(chars)[:30])} (run tools/build_fonts.py)")

    seen = set()
    for rel, line, text in shown_texts(project):
        seen.add(text)
        if text in strings or text in keep or not WORD.search(SPEC.sub("", text)):
            continue
        report.error("T002", rel, line, f'"{text[:60]}" isn\'t in {TABLE}'.replace("\n", "\\n"))
    everything = "\n".join(unescape(project.read(f)) for f in project.files_with_ext(".gd") if not f.startswith(("tests/", "tools/")))
    kotlin = "\n".join(p.read_text(encoding="utf-8") for p in (project.root / "android_plugin").glob("plugin/src/**/*.kt"))
    for key in strings:
        if key not in seen and f'"{key}"' not in everything and f'"{key}"' not in kotlin:
            report.warning("T005", TABLE, 0, f'"{key[:60]}" isn\'t used any more'.replace("\n", "\\n"))
    for rel in project.files_with_ext(".gd"):
        if rel.startswith(("addons/", "tests/", "tools/")) or rel.endswith("debug_overlay.gd"):
            continue
        for n, line in code_lines(project.read(rel)):
            for m in FORMATTED.finditer(line):
                if WORD.search(SPEC.sub("", unescape(m.group(1)))) and unescape(m.group(1)) not in keep:
                    report.error("T006", rel, n, f'"{m.group(1)[:50]}" needs tr() to be translated')
    report.info("T000", TABLE, 0, f"{len(strings)} texts in {len(languages) + 1} languages")


def main(argv: Optional[list[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_common_args(ap)
    args = ap.parse_args(argv)
    project, report = open_project(args.project), Report()
    validate_languages(project, report)
    return finish(report, "validate_languages", args)


if __name__ == "__main__":
    sys.exit(main())
