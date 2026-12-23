#!/usr/bin/env python3
"""Find GDScript that works in the Godot editor but breaks inside the exported .apk.

  A001  writing to res:// (read-only on a phone; use user://)
  A002  res:// file that the export leaves out: excluded by exclude_filter, or not a Godot
        resource and not covered by include_filter
  A003  opening an imported file's source (FileAccess/Image.load on .png, .ogg, .svg ...): the APK
        only contains the converted version; use load()
  A004  desktop-only call (OS.execute, mouse warping, ...) without an OS check around it
  A005  a path that only exists on a PC (/home/..., C:\\..., /tmp/...)                 (warning)
  A006  listing res:// folders with DirAccess: names end in .remap/.import on a phone (warning)
  A007  Engine.get_singleton() without Engine.has_singleton()
  A008  editor-only class in a script that ships with the game
  A009  _process() or _physics_process() that reads or writes files every frame       (warning)
  A011  ads used anywhere except the files in validation_rules.json "ads_only_in", or an ad call
        outside a button handler
  A010  --apk: a game script, scene or data file is missing from the APK

Usage:
    python3 tools/validate_scripts.py [PROJECT_DIR] [--apk game.apk] [--json] [--strict] [--verbose]
Add "# validate:ignore" at the end of a line to skip it.
Exit code: 0 = no errors (warnings allowed unless --strict), 1 = errors found.
"""
from __future__ import annotations

import argparse
import fnmatch
import re
import sys
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apk_tools import Apk, add_common_args, finish, open_apk, open_project  # noqa: E402
from godot_files import GodotProject, Report, parse_resource_text, string_value  # noqa: E402

RESOURCES = {".gd", ".tscn", ".scn", ".tres", ".res", ".gdshader", ".gdshaderinc", ".translation"}
IMPORTED = {".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp", ".tga", ".ogg", ".mp3", ".wav", ".ttf", ".otf",
            ".glb", ".gltf", ".obj", ".fbx", ".csv"}
RES_PATH = re.compile(r'"(res://[^"%{}*]*)"')
DESKTOP_ONLY = re.compile(r"\b(OS\.(?:execute|execute_with_pipe|create_process|create_instance|kill|move_to_trash)"
                          r"|(?:DisplayServer|Input)\.warp_mouse|DisplayServer\.window_set_position"
                          r"|DisplayServer\.global_menu_\w+|NativeMenu\.\w+)\s*\(")
OS_GUARD = re.compile(r"OS\.(?:get_name|has_feature)\s*\(|OS\.is_debug_build|has_feature\(DisplayServer\.")
PC_PATH = re.compile(r'"(?:/home/|/Users/|/tmp/|/mnt/|[A-Za-z]:[\\/])')
EDITOR_ONLY = re.compile(r"\b(EditorInterface|EditorPlugin|EditorScript|EditorFileDialog|EditorExportPlugin"
                         r"|EditorSettings|EditorUndoRedoManager|EditorFileSystem)\b")
FILE_IO = re.compile(r"\b(?:FileAccess\.(?:open|get_file_as_\w+)|DirAccess\.\w+|ResourceSaver\.save)\s*\(")
ADS = re.compile(r"\b(?:AdService|AdMob|MobileAds|InterstitialAd|RewardedAd|AdView|showRewardedAd)\b")
SHOWS_AD = re.compile(r"\bshow_ad\b|\bshowRewardedAd\b")
FUNC = re.compile(r"^(?:static\s+)?func\s+(\w+)")


def code_lines(text: str) -> list[tuple[int, str]]:
    """(line number, code without comments); triple-quoted text and ignored lines are dropped."""
    out = []
    quoted = False
    for n, line in enumerate(text.split("\n"), 1):
        marks = line.count('"""')
        if quoted or marks:
            quoted ^= marks % 2 == 1
            continue
        if "validate:ignore" in line:
            continue
        in_str, cut = "", len(line)
        i = 0
        while i < len(line):
            c = line[i]
            if in_str:
                if c == "\\":
                    i += 1
                elif c == in_str:
                    in_str = ""
            elif c in "\"'":
                in_str = c
            elif c == "#":
                cut = i
                break
            i += 1
        if line[:cut].strip():
            out.append((n, line[:cut]))
    return out


def functions(lines: list[tuple[int, str]]) -> list[tuple[str, list[tuple[int, str]]]]:
    """Splits a script into (function name, lines); "" is everything outside functions."""
    out: list[tuple[str, list[tuple[int, str]]]] = [("", [])]
    for n, line in lines:
        m = FUNC.match(line)
        if m:
            out.append((m.group(1), []))
        elif not line[0].isspace():
            out.append(("", []))
        out[-1][1].append((n, line))
    return out


class ExportFilter:
    def __init__(self, project: GodotProject):
        self.include: list[str] = []
        self.exclude: list[str] = []
        self.found = False
        if "export_presets.cfg" not in project.file_set:
            return
        sections, _ = parse_resource_text(project.read("export_presets.cfg"))
        for s in sections:
            if string_value(s.props.get("platform", "")) == "Android":
                self.found = True
                self.include = self._split(s.props.get("include_filter"))
                self.exclude = self._split(s.props.get("exclude_filter"))
                return

    @staticmethod
    def _split(raw: Optional[str]) -> list[str]:
        return [p.strip() for p in (string_value(raw or "") or "").split(",") if p.strip()]

    def why_missing(self, rel: str) -> Optional[str]:
        if not self.found:
            return None
        for pat in self.exclude:
            if fnmatch.fnmatch(rel, pat):
                return f'exclude_filter "{pat}" leaves it out of the APK'
        ext = Path(rel).suffix.lower()
        if ext and ext not in RESOURCES | IMPORTED and not any(fnmatch.fnmatch(rel, p) for p in self.include):
            return "it isn't a Godot resource and include_filter doesn't list it"
        return None


def shipped_scripts(project: GodotProject, export: ExportFilter) -> list[str]:
    return [f for f in project.files_with_ext(".gd")
            if not f.startswith("addons/") and not any(fnmatch.fnmatch(f, p) for p in export.exclude)]


def check_script(project: GodotProject, rel: str, export: ExportFilter, report: Report) -> None:
    text = project.read(rel)
    is_tool = text.lstrip().startswith("@tool")
    whole = code_lines(text)
    for name, lines in functions(whole):
        body = "\n".join(l for _, l in lines)
        for n, line in lines:
            for path in RES_PATH.findall(line):
                target = project.res_to_rel(path)
                writes = re.search(r"FileAccess\.open\w*\([^)]*FileAccess\.(?:WRITE|READ_WRITE|WRITE_READ)", line) or \
                    re.search(r"ResourceSaver\.save\s*\(|\.save_(?:png|jpg|webp)\s*\(|DirAccess\.(?:make_dir|remove|rename|copy)", line)
                if writes:
                    report.error("A001", rel, n, f'writes to "{path}": res:// is read-only on a phone; use user://')
                    continue
                if not target or target.endswith("/") or "." not in target.rsplit("/", 1)[-1]:
                    if re.search(r"DirAccess\.\w+", line) and ".remap" not in body:
                        report.warning("A006", rel, n, f'lists "{path}": files are called .remap/.import on a phone; '
                                                       "use ResourceLoader.list_directory()")
                    continue
                why = export.why_missing(target)
                if why:
                    report.error("A002", rel, n, f'"{path}" won\'t exist on the phone: {why}')
                elif Path(target).suffix.lower() in IMPORTED and re.search(
                        r"FileAccess\.\w+\s*\(|\bImage\.load_from_file\s*\(|\.load_from_file\s*\(", line):
                    report.error("A003", rel, n, f'opens "{path}" as a file: the APK only has the imported version; use load()')
            m = DESKTOP_ONLY.search(line)
            if m and not OS_GUARD.search(body):
                report.error("A004", rel, n, f"{m.group(1)}() doesn't work on Android and no OS check protects it")
            if PC_PATH.search(line):
                report.warning("A005", rel, n, "path that only exists on a PC")
            if EDITOR_ONLY.search(line) and not is_tool:
                report.error("A008", rel, n, f"{EDITOR_ONLY.search(line).group(1)} doesn't exist in an exported game")
            if name in ("_process", "_physics_process", "_draw") and FILE_IO.search(line):
                report.warning("A009", rel, n, f"file access inside {name}() runs every frame and makes a phone stutter")
        if "Engine.get_singleton(" in body and "has_singleton(" not in body and "is_available()" not in body:
            n = next(n for n, l in lines if "Engine.get_singleton(" in l)
            report.error("A007", rel, n, "Engine.get_singleton() without has_singleton(): fails where the plugin is missing")


def check_ads(project: GodotProject, scripts: list[str], report: Report) -> None:
    """Ads may only appear when the player asks for them."""
    allowed = project.rules.get("ads_only_in")
    if allowed is None:
        return
    for rel in scripts:
        for name, lines in functions(code_lines(project.read(rel))):
            for n, line in lines:
                if "class_name AdService" in line:
                    continue
                if rel not in allowed:
                    if ADS.search(line) or SHOWS_AD.search(line):
                        report.error("A011", rel, n, "ads may only be shown by the Watch Ads button in the main menu")
                elif SHOWS_AD.search(line) and not rel.endswith("ad_service.gd") and not re.match(r"_on_\w+_pressed$", name):
                    report.error("A011", rel, n, f"ad call in {name or 'the script body'}(): only a button press may show an ad")


def check_apk(project: GodotProject, apk: Apk, export: ExportFilter, report: Report) -> None:
    wanted = set(shipped_scripts(project, export))
    wanted |= {f for f in project.files_with_ext(".tscn", ".tres") if not f.startswith(("addons/", "android"))
               and not any(fnmatch.fnmatch(f, p) for p in export.exclude)}
    wanted |= {f for f in project.files if any(fnmatch.fnmatch(f, p) for p in export.include)
               and not any(fnmatch.fnmatch(f, p) for p in export.exclude)}
    for rel in list(wanted):
        if rel.endswith(".gd"):
            for _, line in code_lines(project.read(rel)):
                wanted |= {project.res_to_rel(p) for p in RES_PATH.findall(line)
                           if Path(project.res_to_rel(p)).suffix and project.res_to_rel(p) in project.file_set}
    missing = [rel for rel in sorted(wanted) if apk.asset(rel) is None]
    for rel in missing:
        report.error("A010", rel, 0, "not in the APK (old build, or left out of the export)")
    leaked = [n for n in apk.names if n.startswith(("assets/tests/", "assets/tools/"))]
    if leaked:
        report.warning("A010", leaked[0][7:], 0, f"{len(leaked)} test/tool files ended up in the APK")
    report.info("A010", str(apk.path.name), 0, f"{len(wanted) - len(missing)} of {len(wanted)} game files found in the APK")


def validate_scripts(project: GodotProject, report: Report, apk: Optional[Apk] = None) -> None:
    export = ExportFilter(project)
    if not export.found:
        report.warning("A002", "export_presets.cfg", 0, "no Android export preset: export filters not checked")
    scripts = shipped_scripts(project, export)
    for rel in scripts:
        check_script(project, rel, export, report)
    check_ads(project, scripts, report)
    report.info("A000", "", 0, f"{len(scripts)} scripts checked")
    if apk:
        check_apk(project, apk, export, report)


def main(argv: Optional[list[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_common_args(ap)
    ap.add_argument("--apk", help="also check that an exported APK contains the game's files")
    args = ap.parse_args(argv)
    project, report = open_project(args.project), Report()
    validate_scripts(project, report, open_apk(args.apk, report, "A010"))
    return finish(report, "validate_scripts", args)


if __name__ == "__main__":
    sys.exit(main())
