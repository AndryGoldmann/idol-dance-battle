#!/usr/bin/env python3
"""Validate a Godot 4 project before you commit, export or ship it.

Static checks (no Godot needed):
  P001  project.godot missing/unparsable, not a Godot 4 project (config_version=5)
  P002  application settings: name, main scene, icon, Godot version feature
  P003  autoloads: file missing, not a Node, name clashes with a class
  P004  res:// paths in scripts/scenes/resources/configs/JSON that don't exist (or only
        exist with different letter case: fine on Windows, broken on Android/Linux)
  P005  GDScript: Godot 3 syntax, mixed tab/space indentation, duplicate class_name,
        class_name hiding an engine class, unknown extends, undeclared emit_signal()
  P006  input actions used in scripts but missing from the Input Map
  P007  JSON files that don't parse
  P008  game data rules (tools/validation_rules.json): poses use body bones only,
        mirror ids, tiers, songs point at existing audio
  P009  body-landmark policy: the MediaPipe landmark lists in GDScript, the Android plugin
        and the PC bridge are identical and contain no face/finger landmarks
  P010  Android export preset: camera permission, package name, Gradle build for plugins,
        arm64, min/target SDK, non-resource data files included, no committed passwords
  P011  addons: enabled plugins have a valid plugin.cfg/script; Android AAR present;
        Gradle and export-plugin dependency versions match
  P012  rendering settings suitable for mobile (renderer, ETC2/ASTC)
  P013  duplicate or orphaned .uid files
  P014  Autoload.member / ClassName.member that the script doesn't declare (Godot only
        notices this for autoloads when the line runs, so it's easy to ship)
  S0xx  all scene/resource checks from validate_scenes.py (skip with --skip-scenes)

Engine checks (need a Godot 4 binary: --godot PATH or the GODOT environment variable):
  E001  headless import reports errors
  E002  a script or scene fails to load/instantiate inside the project (tools/engine_check.gd)
  E003  unit tests fail (tests/run_tests.gd)                      --tests
  E004  the automated smoke play-through fails                    --smoke

Usage:
    python3 tools/validate_project.py [PROJECT_DIR] [--godot PATH] [--tests] [--smoke]
                                      [--skip-scenes] [--json] [--strict] [--verbose]
Exit code: 0 = no errors, 1 = errors (or warnings with --strict), 2 = bad usage.
"""
from __future__ import annotations

import argparse
import fnmatch
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from godot_files import (GodotProject, Report, bool_value, config_value, find_project_root,  # noqa: E402
                         int_value, packed_strings, parse_int_list, parse_resource_text, string_value)
from validate_scenes import validate_scenes  # noqa: E402

BUILTIN_ACTIONS_PREFIX = "ui_"
RESOURCE_EXTENSIONS = {
    ".tscn", ".scn", ".tres", ".res", ".gd", ".gdshader", ".shader", ".png", ".jpg", ".jpeg", ".webp", ".svg",
    ".bmp", ".tga", ".exr", ".hdr", ".ogg", ".mp3", ".wav", ".ttf", ".otf", ".woff", ".woff2", ".fnt", ".glb",
    ".gltf", ".obj", ".fbx", ".blend", ".dae", ".csv", ".translation", ".material", ".mesh", ".anim",
}
SECRET_KEYS = ("keystore/release_password", "keystore/debug_password", "keystore/release_user")
JAVA_PACKAGE = re.compile(r"^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$")
JAVA_KEYWORDS = {"abstract", "class", "default", "do", "final", "import", "new", "package", "public", "static",
                 "switch", "this", "throw", "try", "void", "int", "char", "byte", "case", "goto", "const"}


class ProjectValidator:
    def __init__(self, project: GodotProject, report: Report):
        self.p = project
        self.r = report
        self.rules = project.rules
        self.sections: list = []

    def run_static(self, include_scenes: bool = True) -> None:
        if not self._check_project_file():
            return
        self._check_autoloads()
        self._check_res_paths()
        self._check_scripts()
        self._check_input_actions()
        self._check_json()
        self._check_data_rules()
        self._check_landmark_policy()
        self._check_android_export()
        self._check_addons()
        self._check_rendering()
        self._check_uids()
        self._check_member_access()
        if include_scenes:
            validate_scenes(self.p, self.r)

    # ------------------------------------------------------------------ P001/P002
    def _check_project_file(self) -> bool:
        if "project.godot" not in self.p.file_set:
            self.r.error("P001", "project.godot", 0, "project.godot not found")
            return False
        sections, errors = parse_resource_text(self.p.read("project.godot"))
        for line, msg in errors:
            self.r.error("P001", "project.godot", line, msg)
        self.sections = sections
        version = int_value(config_value(sections, "", "config_version"))
        if version != 5:
            self.r.error("P001", "project.godot", 1, f"config_version={version}: this is not a Godot 4 project (expected 5)")
        if "_invalid" in self.rules:
            self.r.error("P001", "tools/validation_rules.json", 0, "validation_rules.json is not valid JSON")
        name = string_value(config_value(sections, "application", "config/name") or "")
        if not name:
            self.r.error("P002", "project.godot", 0, "application/config/name is empty")
        main_raw = config_value(sections, "application", "run/main_scene")
        main = string_value(main_raw or "")
        if not main:
            self.r.error("P002", "project.godot", 0, "no main scene (application/run/main_scene)")
        elif main.startswith("uid://"):
            if not any(main in self.p.read(f) for f in self.p.files if f.endswith((".uid", ".tscn"))):
                self.r.error("P002", "project.godot", 0, f"main scene uid {main} not found")
        elif not self.p.exists(self.p.res_to_rel(main)):
            self.r.error("P002", "project.godot", 0, f"main scene {main} not found")
        icon = string_value(config_value(sections, "application", "config/icon") or "")
        if icon and not self.p.exists(self.p.res_to_rel(icon)):
            self.r.error("P002", "project.godot", 0, f"icon {icon} not found")
        features = packed_strings(config_value(sections, "application", "config/features") or "")
        wanted = str(self.rules.get("godot_version", ""))
        versions = [f for f in features if re.match(r"^\d+\.\d+", f)]
        if not versions:
            self.r.warning("P002", "project.godot", 0, "config/features has no Godot version (e.g. \"4.8\")")
        elif wanted and versions[0] != wanted:
            self.r.warning("P002", "project.godot", 0, f"project is for Godot {versions[0]}, rules expect {wanted}")
        if self.p.class_db and versions and not self.p.class_db.version.startswith(f"Godot Engine v{versions[0]}"):
            self.r.info("P002", "project.godot", 0, f"class database is from {self.p.class_db.version}; "
                        "regenerate it with tools/update_godot_classes.py if checks look wrong")
        orientation = self.rules.get("orientation")
        if orientation:
            raw = int_value(config_value(sections, "display", "window/handheld/orientation")) or 0
            expected = {"landscape": 0, "portrait": 1}.get(orientation)
            if expected is not None and raw != expected:
                self.r.error("P002", "project.godot", 0, f"display/window/handheld/orientation should be {orientation}")
        return True

    # ------------------------------------------------------------------ P003
    def _check_autoloads(self) -> None:
        names = set()
        for s in self.sections:
            if s.tag != "autoload":
                continue
            for name, raw in s.props.items():
                line = s.prop_lines.get(name, s.line)
                path = (string_value(raw) or "").lstrip("*")
                rel = self.p.res_to_rel(path)
                names.add(name)
                if not self.p.exists(rel):
                    self.r.error("P003", "project.godot", line, f"autoload {name}: {path} not found")
                    continue
                if name in self.p.class_index():
                    self.r.error("P003", "project.godot", line, f"autoload {name} has the same name as class_name in res://{self.p.class_index()[name]}")
                if self.p.class_db and self.p.class_db.has(name):
                    self.r.error("P003", "project.godot", line, f"autoload {name} hides the engine class {name}")
                if rel.endswith(".gd"):
                    _, base = self.p.script_chain(rel)
                    if base and self.p.class_db and not self.p.class_db.is_a(base, "Node"):
                        self.r.error("P003", "project.godot", line, f"autoload {name} must extend Node (it extends {base})")
                    info = self.p.script(rel)
                    if info and info.class_name == name:
                        self.r.error("P003", rel, info.class_name_line, f"class_name {name} clashes with the autoload of the same name")

    # ------------------------------------------------------------------ P004
    def _check_res_paths(self) -> None:
        for rel in self.p.files:
            ext = os.path.splitext(rel)[1]
            if ext not in (".gd", ".tscn", ".tres", ".cfg", ".godot", ".json", ".gdshader"):
                continue
            if rel.endswith(".import"):
                continue
            text = self.p.read(rel)
            if ext == ".gd":
                info = self.p.script(rel)
                # a bare folder in a plain string (e.g. a list of folders to skip) may not exist yet
                refs = [(line, path) for line, path, ctx in (info.res_paths if info else [])
                        if ctx != "string" or os.path.splitext(path)[1]]
            else:
                refs = [(text.count("\n", 0, m.start()) + 1, m.group(1)) for m in re.finditer(r'"(res://[^"]*)"', text)]
            if rel == self.rules.get("songs_data"):  # P008 checks downloadable songs.
                songs = self._load_json(rel)
                downloads = {s.get("path") for s in songs if isinstance(s, dict) and s.get("download")} if isinstance(songs, list) else set()
                refs = [r for r in refs if r[1] not in downloads]
            for line, path in refs:
                self._check_one_path(rel, line, path)

    def _check_one_path(self, rel: str, line: int, path: str) -> None:
        if any(c in path for c in "%{}*?") or path in ("res://", "res:///"):
            return  # formatted, wildcard or root
        target = self.p.res_to_rel(path).split("::")[0]
        if self.p.exists(target):
            return
        real = self.p.case_mismatch(target)
        if real:
            self.r.error("P004", rel, line, f"{path} has the wrong letter case (file is res://{real}): works on Windows, fails on Android")
        else:
            self.r.error("P004", rel, line, f"{path} does not exist")

    # ------------------------------------------------------------------ P005
    def _check_scripts(self) -> None:
        classes: dict[str, str] = {}
        for rel in self.p.files_with_ext(".gd"):
            info = self.p.script(rel)
            if info is None:
                continue
            for line, msg in info.godot3:
                self.r.error("P005", rel, line, msg)
            for line, msg in info.indentation[:3]:
                self.r.error("P005", rel, line, f"{msg} (GDScript refuses to load this)")
            if info.class_name:
                if info.class_name in classes:
                    self.r.error("P005", rel, info.class_name_line, f"class_name {info.class_name} is also declared in res://{classes[info.class_name]}")
                else:
                    classes[info.class_name] = rel
                if self.p.class_db and (self.p.class_db.has(info.class_name) or info.class_name in self.p.class_db.builtin_types):
                    self.r.error("P005", rel, info.class_name_line, f"class_name {info.class_name} hides the engine class of the same name")
            if info.extends:
                ext = info.extends
                if ext.startswith("res://"):
                    if not self.p.exists(self.p.res_to_rel(ext)):
                        self.r.error("P005", rel, info.extends_line, f"extends {ext}: file not found")
                elif "." not in ext and ext not in self.p.class_index() and self.p.class_db and not self.p.class_db.has(ext):
                    self.r.error("P005", rel, info.extends_line, f"extends unknown class {ext}")
            declared = self.p.script_signals(rel)
            for line, sig in info.emitted_signals:
                if sig and sig not in declared:
                    self.r.warning("P005", rel, line, f'emit_signal("{sig}"): signal not declared in this script or its bases')

    # ------------------------------------------------------------------ P006
    def _check_input_actions(self) -> None:
        actions = set()
        for s in self.sections:
            if s.tag == "input":
                actions.update(s.props.keys())
        for rel in self.p.files_with_ext(".gd"):
            info = self.p.script(rel)
            for line, action in (info.input_actions if info else []):
                if action and not action.startswith(BUILTIN_ACTIONS_PREFIX) and action not in actions:
                    self.r.error("P006", rel, line, f'input action "{action}" is not in the Input Map (Project Settings > Input Map)')

    # ------------------------------------------------------------------ P007
    def _check_json(self) -> None:
        for rel in self.p.files_with_ext(".json"):
            try:
                json.loads(self.p.read(rel))
            except json.JSONDecodeError as e:
                self.r.error("P007", rel, e.lineno, f"invalid JSON: {e.msg}")

    def _load_json(self, rel: str):
        try:
            return json.loads(self.p.read(rel))
        except json.JSONDecodeError:
            return None

    # ------------------------------------------------------------------ P008
    def _check_data_rules(self) -> None:
        pose_file = self.rules.get("pose_data")
        allowed_bones = set(self.rules.get("allowed_bones", []))
        if pose_file:
            data = self._load_json(pose_file) if pose_file in self.p.file_set else None
            if pose_file not in self.p.file_set:
                self.r.error("P008", pose_file, 0, "pose data file not found")
            elif isinstance(data, dict):
                ids: dict[str, int] = {}
                tiers: dict[int, int] = {}
                for n, pose in enumerate(data.get("poses", [])):
                    where = f"pose #{n} ({pose.get('id', '?')})"
                    pid = pose.get("id")
                    if not pid:
                        self.r.error("P008", pose_file, 0, f"{where} has no id")
                        continue
                    for key in ("id", "mirror_id"):
                        v = pose.get(key)
                        if v:
                            if v in ids:
                                self.r.error("P008", pose_file, 0, f'{where}: id "{v}" is used twice')
                            ids[v] = n
                    tier = pose.get("tier", 1)
                    if not isinstance(tier, int) or not 0 <= tier <= 3:
                        self.r.error("P008", pose_file, 0, f"{where}: tier must be 0..3")
                    else:
                        tiers[tier] = tiers.get(tier, 0) + (2 if pose.get("mirror_id") else 1)
                    bones = pose.get("bones", {})
                    if not bones:
                        self.r.error("P008", pose_file, 0, f"{where} scores no bones")
                    for bone, angle in bones.items():
                        if allowed_bones and bone not in allowed_bones:
                            self.r.error("P008", pose_file, 0, f'{where}: "{bone}" is not a tracked body bone '
                                         "(face and fingers are not tracked)")
                        if not isinstance(angle, (int, float)) or not 0 <= angle <= 360:
                            self.r.error("P008", pose_file, 0, f"{where}: angle of {bone} must be a number in 0..360")
                minimum = int(self.rules.get("min_poses_per_tier", 0))
                for tier in (1, 2, 3):
                    if minimum and tiers.get(tier, 0) < minimum:
                        self.r.warning("P008", pose_file, 0, f"only {tiers.get(tier, 0)} poses in tier {tier} (want {minimum}+)")
        songs_file = self.rules.get("songs_data")
        if songs_file and songs_file in self.p.file_set:
            data = self._load_json(songs_file)
            if not isinstance(data, list):
                self.r.error("P008", songs_file, 0, "songs file must be a JSON array")
                return
            for n, song in enumerate(data):
                path = song.get("path", "")
                if not song.get("id"):
                    self.r.error("P008", songs_file, 0, f"song #{n} has no id")
                download = song.get("download", "")
                if download and not (download.startswith("https://") and re.fullmatch(r"[0-9a-f]{64}", song.get("sha256", ""))):
                    self.r.error("P008", songs_file, 0, f"song #{n}: a download needs an https address and a sha256")
                if download and path and not self.p.exists(self.p.res_to_rel(path)):
                    self.r.info("P008", songs_file, 0, f"{song.get('title')} is not downloaded: the game hides it "
                                "(Godot: Project > Tools > Download the Otomusu songs)")
                elif not path or not self.p.exists(self.p.res_to_rel(path)):
                    self.r.error("P008", songs_file, 0, f"song #{n}: audio {path or '(none)'} not found")
                if not isinstance(song.get("record_sound", False), bool):
                    self.r.error("P008", songs_file, 0, f"song #{n}: record_sound must be true or false")
                elif song.get("record_sound") and not str(song.get("license") or "").strip():
                    self.r.error("P008", songs_file, 0, f"song #{n}: record_sound needs a license that allows music in videos")
                bpm = song.get("bpm", 0)
                if not isinstance(bpm, (int, float)) or bpm < 0 or bpm > 300:
                    self.r.error("P008", songs_file, 0, f"song #{n}: bpm must be 0 (auto-detect) or up to 300")

    # ------------------------------------------------------------------ P009
    def _check_landmark_policy(self) -> None:
        sources = self.rules.get("landmark_sync", [])
        allowed = set(self.rules.get("allowed_mediapipe_landmarks", []))
        found: list[tuple[str, list[int]]] = []
        for entry in sources:
            rel, name = entry.get("file", ""), entry.get("name", "")
            if not self._on_disk(rel):
                self.r.error("P009", rel, 0, f"landmark list file not found (expected {name})")
                continue
            text = self.p.read(rel)
            m = re.search(rf"\b{re.escape(name)}\b[^=\n]*=\s*([^\n]*(?:\n[^\n]*){{0,3}})", text)
            values = parse_int_list(m.group(1)) if m else None
            if values is None:
                self.r.error("P009", rel, 0, f"could not find the landmark list {name}")
                continue
            line = text.count("\n", 0, m.start()) + 1
            found.append((rel, values))
            bad = [v for v in values if allowed and v not in allowed]
            if bad:
                self.r.error("P009", rel, line, f"{name} uses landmarks {bad}: face (0-10) and finger (17-22) landmarks are not allowed")
            if len(set(values)) != len(values):
                self.r.error("P009", rel, line, f"{name} lists a landmark twice")
        if len(found) > 1:
            first_rel, first = found[0]
            for rel, values in found[1:]:
                if values != first:
                    self.r.error("P009", rel, 0, f"landmark list differs from {first_rel}: the pose packet layout would not match")

    def _on_disk(self, rel: str) -> bool:
        """Also true inside .gdignore folders (e.g. android_plugin/), which the scan skips."""
        return bool(rel) and (self.p.root / rel).is_file()

    # ------------------------------------------------------------------ P010
    def _check_android_export(self) -> None:
        if not self.rules.get("android", True):
            return
        if "export_presets.cfg" not in self.p.file_set:
            self.r.warning("P010", "export_presets.cfg", 0, "no export presets yet (Project > Export > Add Android)")
            return
        sections, errors = parse_resource_text(self.p.read("export_presets.cfg"))
        for line, msg in errors:
            self.r.error("P010", "export_presets.cfg", line, msg)
        presets = [s for s in sections if re.fullmatch(r"preset\.\d+", s.tag)]
        options = {s.tag: s for s in sections if re.fullmatch(r"preset\.\d+\.options", s.tag)}
        android = [s for s in presets if string_value(s.props.get("platform", "")) == "Android"]
        if not android:
            self.r.error("P010", "export_presets.cfg", 0, "no Android export preset")
            return
        needs_plugin = any(f.startswith("addons/") and f.endswith("plugin.cfg") and self._addon_is_android(f) for f in self.p.files)
        data_files = self._runtime_data_files()
        for preset in android:
            name = string_value(preset.props.get("name", "")) or preset.tag
            opts = options.get(preset.tag + ".options")
            if opts is None:
                self.r.error("P010", "export_presets.cfg", preset.line, f'preset "{name}" has no options section')
                continue

            def opt(key: str) -> Optional[str]:
                return opts.props.get(key)

            def line_of(key: str) -> int:
                return opts.prop_lines.get(key, opts.line)

            for perm in self.rules.get("required_android_permissions", []):
                if bool_value(opt(f"permissions/{perm}")) is not True:
                    self.r.error("P010", "export_presets.cfg", line_of(f"permissions/{perm}"),
                                 f'preset "{name}": permissions/{perm} must be enabled')
            pkg = string_value(opt("package/unique_name") or "") or ""
            if not JAVA_PACKAGE.match(pkg) or any(part in JAVA_KEYWORDS for part in pkg.split(".")):
                self.r.error("P010", "export_presets.cfg", line_of("package/unique_name"),
                             f'preset "{name}": package/unique_name "{pkg}" must look like com.company.game (lowercase, no dashes)')
            if needs_plugin and bool_value(opt("gradle_build/use_gradle_build")) is not True:
                self.r.error("P010", "export_presets.cfg", line_of("gradle_build/use_gradle_build"),
                             f'preset "{name}": Android plugins need gradle_build/use_gradle_build=true')
            if bool_value(opt("architectures/arm64-v8a")) is not True:
                self.r.error("P010", "export_presets.cfg", line_of("architectures/arm64-v8a"),
                             f'preset "{name}": enable architectures/arm64-v8a (required by Google Play)')
            min_sdk = int_value(opt("gradle_build/min_sdk"))
            want_min = int(self.rules.get("android_min_sdk", 24))
            if min_sdk is not None and min_sdk < want_min:
                self.r.error("P010", "export_presets.cfg", line_of("gradle_build/min_sdk"),
                             f'preset "{name}": min_sdk {min_sdk} is below {want_min} (needed by CameraX/MediaPipe)')
            target = int_value(opt("gradle_build/target_sdk"))
            want_target = int(self.rules.get("android_min_target_sdk", 35))
            if target is not None and target < want_target:
                self.r.error("P010", "export_presets.cfg", line_of("gradle_build/target_sdk"),
                             f'preset "{name}": target_sdk {target} is below {want_target} (Google Play requirement)')
            for key in SECRET_KEYS:
                value = string_value(opt(key) or "")
                if value:
                    self.r.warning("P010", "export_presets.cfg", line_of(key),
                                   f'preset "{name}": {key} is filled in; keep keystore secrets out of version control '
                                   "(use the GODOT_ANDROID_KEYSTORE_* environment variables)")
            include = [p.strip() for p in (string_value(preset.props.get("include_filter", "")) or "").split(",") if p.strip()]
            exclude = [p.strip() for p in (string_value(preset.props.get("exclude_filter", "")) or "").split(",") if p.strip()]
            for rel, line, src in data_files:
                if not any(fnmatch.fnmatch(rel, pat) for pat in include):
                    self.r.error("P010", "export_presets.cfg", preset.line,
                                 f'preset "{name}": res://{rel} (read by {src}:{line}) is not a resource, so it must be '
                                 'listed in include_filter or it will be missing from the APK')
                if any(fnmatch.fnmatch(rel, pat) for pat in exclude):
                    self.r.error("P010", "export_presets.cfg", preset.line, f'preset "{name}": exclude_filter removes res://{rel}, which the game reads')

    def _runtime_data_files(self) -> list[tuple[str, int, str]]:
        """Non-resource files (json, txt, ...) referenced from scripts: they need include_filter."""
        out = []
        seen = set()
        for rel in self.p.files_with_ext(".gd"):
            if rel.startswith(("tests/", "tools/", "addons/")):
                continue
            info = self.p.script(rel)
            for line, path, _ in (info.res_paths if info else []):
                target = self.p.res_to_rel(path)
                ext = os.path.splitext(target)[1].lower()
                if ext and ext not in RESOURCE_EXTENSIONS and target in self.p.file_set and target not in seen:
                    seen.add(target)
                    out.append((target, line, rel))
        return out

    def _addon_is_android(self, cfg_rel: str) -> bool:
        folder = cfg_rel.rsplit("/", 1)[0]
        for f in self.p.files:
            if f.startswith(folder + "/") and f.endswith(".gd") and "_get_android_libraries" in self.p.read(f):
                return True
        return False

    # ------------------------------------------------------------------ P011
    def _check_addons(self) -> None:
        enabled = packed_strings(config_value(self.sections, "editor_plugins", "enabled") or "")
        for cfg_path in enabled:
            rel = self.p.res_to_rel(cfg_path)
            if rel not in self.p.file_set:
                self.r.error("P011", "project.godot", 0, f"enabled plugin {cfg_path} not found")
                continue
            sections, errors = parse_resource_text(self.p.read(rel))
            for line, msg in errors:
                self.r.error("P011", rel, line, msg)
            for key in ("name", "script"):
                if not string_value(config_value(sections, "plugin", key) or ""):
                    self.r.error("P011", rel, 0, f"[plugin] {key} is missing")
            script = string_value(config_value(sections, "plugin", "script") or "")
            if script:
                script_rel = rel.rsplit("/", 1)[0] + "/" + script if not script.startswith("res://") else self.p.res_to_rel(script)
                if script_rel not in self.p.file_set:
                    self.r.error("P011", rel, 0, f"plugin script {script} not found")
                else:
                    info = self.p.script(script_rel)
                    if info and not info.is_tool:
                        self.r.error("P011", script_rel, 1, "editor plugin scripts must start with @tool")
                    _, base = self.p.script_chain(script_rel)
                    if base and base != "EditorPlugin":
                        self.r.error("P011", script_rel, 1, f"plugin script must extend EditorPlugin (extends {base})")
            if self._addon_is_android(rel):
                folder = rel.rsplit("/", 1)[0]
                if not any(f.startswith(folder + "/") and f.endswith(".aar") for f in self.p.files):
                    self.r.warning("P011", rel, 0, "Android plugin AAR not built yet: exports will run without it "
                                   "(build android_plugin, see README)")
        sync = self.rules.get("dependency_sync")
        if sync:
            gradle, gd = sync.get("gradle", ""), sync.get("gdscript", "")
            if self._on_disk(gradle) and self._on_disk(gd):
                pat = re.compile(r'"([\w.\-]+:[\w.\-]+:[\w.\-]+)"')
                g_deps = {d for d in pat.findall(self.p.read(gradle)) if not d.startswith("org.godotengine:")}
                s_deps = set(pat.findall(self.p.read(gd)))
                for dep in sorted(g_deps - s_deps):
                    self.r.error("P011", gd, 0, f"{dep} is in {gradle} but not in the export plugin's dependency list")
                for dep in sorted(s_deps - g_deps):
                    self.r.error("P011", gd, 0, f"{dep} is in the export plugin but not in {gradle}")

    # ------------------------------------------------------------------ P012
    def _check_rendering(self) -> None:
        if not self.rules.get("android", True):
            return
        method = string_value(config_value(self.sections, "rendering", "renderer/rendering_method") or "") or "forward_plus"
        mobile = string_value(config_value(self.sections, "rendering", "renderer/rendering_method.mobile") or "") or method
        if mobile == "forward_plus":
            self.r.warning("P012", "project.godot", 0, "Forward+ renderer on mobile: use 'mobile' or 'gl_compatibility' for phones")
        etc = bool_value(config_value(self.sections, "rendering", "textures/vram_compression/import_etc2_astc"))
        if etc is not True:
            self.r.error("P012", "project.godot", 0, "rendering/textures/vram_compression/import_etc2_astc must be true for Android exports")

    # ------------------------------------------------------------------ P013
    def _check_uids(self) -> None:
        owners: dict[str, str] = {}
        for rel in self.p.files:
            uid = None
            if rel.endswith(".uid"):
                uid = self.p.read(rel).strip()
                if rel[:-4] not in self.p.file_set:
                    self.r.warning("P013", rel, 0, f"orphaned .uid file: res://{rel[:-4]} no longer exists (delete it)")
            elif rel.endswith((".tscn", ".tres")):
                m = re.search(r'^\[gd_(?:scene|resource)[^\]]*uid="(uid://[^"]+)"', self.p.read(rel), re.M)
                uid = m.group(1) if m else None
            if uid:
                if uid in owners:
                    self.r.error("P013", rel, 0, f"uid {uid} is also used by {owners[uid]} (copied file?) - "
                                 "Godot will load the wrong resource")
                else:
                    owners[uid] = rel


    # ------------------------------------------------------------------ P014
    def _autoload_scripts(self) -> dict[str, str]:
        out = {}
        for s in self.sections:
            if s.tag == "autoload":
                for name, raw in s.props.items():
                    rel = self.p.res_to_rel((string_value(raw) or "").lstrip("*"))
                    if rel.endswith(".gd") and rel in self.p.file_set:
                        out[name] = rel
        return out

    def _declared_members(self, rel: str) -> Optional[set[str]]:
        chain, base = self.p.script_chain(rel)
        if base is None or self.p.class_db is None:
            return None  # can't resolve the whole chain: don't guess
        out: set[str] = {"new"}
        for info in chain:
            out.update(info.functions, info.variables, info.signals, info.constants, info.inner_classes, info.enums)
        out.update(self.p.class_db.members(base))
        return out

    def _check_member_access(self) -> None:
        targets = dict(self.p.class_index())
        targets.update(self._autoload_scripts())
        cache: dict[str, Optional[set[str]]] = {}
        for rel in self.p.files_with_ext(".gd"):
            info = self.p.script(rel)
            if info is None:
                continue
            for line, name, member in info.member_access:
                target = targets.get(name)
                if target is None or line in info.ignored_lines or name in info.variables or name in info.constants:
                    continue
                if target not in cache:
                    cache[target] = self._declared_members(target)
                members = cache[target]
                if members is not None and member not in members:
                    kind = "autoload" if name in self._autoload_scripts() else "class"
                    self.r.error("P014", rel, line, f"{name}.{member}: {kind} {name} (res://{target}) has no member "
                                 f'"{member}"')


# ---------------------------------------------------------------------- engine checks

def find_godot(explicit: Optional[str]) -> Optional[str]:
    for candidate in (explicit, os.environ.get("GODOT"), os.environ.get("GODOT_BIN")):
        if candidate and (Path(candidate).exists() or shutil.which(candidate)):
            return candidate
    for name in ("godot", "godot4"):
        if shutil.which(name):
            return name
    return None


ERROR_LINE = re.compile(r"^(SCRIPT ERROR|ERROR|USER ERROR|Parse Error)", re.M)
IGNORED_ERRORS = (
    "Condition \"!is_inside_tree()\"",  # noisy headless editor messages unrelated to the project
    "Attempting to parent and popup a dialog that already has a parent",
)


def _run(cmd: list[str], cwd: Path, timeout: int) -> tuple[int, str]:
    try:
        proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
        return proc.returncode, (proc.stdout or "") + (proc.stderr or "")
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        return 124, out + f"\n(timed out after {timeout}s)"


def _error_blocks(output: str) -> list[str]:
    lines = output.splitlines()
    blocks = []
    for i, line in enumerate(lines):
        if ERROR_LINE.match(line) and not any(ig in line for ig in IGNORED_ERRORS):
            detail = lines[i + 1].strip() if i + 1 < len(lines) and lines[i + 1].startswith(" ") else ""
            blocks.append(f"{line.strip()} {detail}".strip())
    return blocks


def run_engine_checks(godot: str, root: Path, report: Report, tests: bool, smoke: bool, smoke_speed: float) -> None:
    base = [godot, "--headless", "--path", str(root)]
    code, out = _run(base + ["--import"], root, 600)
    for block in _error_blocks(out):
        report.error("E001", "", 0, f"import: {block}")
    if code not in (0,):
        report.error("E001", "", 0, f"headless import exited with code {code}")
    checker = root / "tools" / "engine_check.gd"
    if checker.exists():
        code, out = _run(base + ["-s", "res://tools/engine_check.gd"], root, 300)
        for line in out.splitlines():
            if line.startswith("ENGINE_CHECK_FAIL "):
                _, rel, msg = line.split(" ", 2)
                report.error("E002", rel.replace("res://", ""), 0, msg)
        for block in _error_blocks(out):
            report.error("E002", "", 0, block)
        done = re.search(r"ENGINE_CHECK_DONE checked=(\d+)", out)
        if done:
            report.info("E002", "", 0, f"engine loaded {done.group(1)} scripts/scenes/resources")
        else:
            report.error("E002", "tools/engine_check.gd", 0, f"engine check did not finish (exit {code})")
    if tests and (root / "tests" / "run_tests.gd").exists():
        code, out = _run(base + ["-s", "res://tests/run_tests.gd"], root, 600)
        for line in out.splitlines():
            if line.startswith("FAIL "):
                report.error("E003", "tests", 0, line[5:])
        for block in _error_blocks(out):
            report.error("E003", "tests", 0, block)
        summary = [line for line in out.splitlines() if line.startswith("Ran ")]
        if code != 0 or not summary:
            report.error("E003", "tests", 0, f"unit tests failed (exit {code}) {summary[-1] if summary else ''}".strip())
        else:
            report.info("E003", "tests", 0, summary[-1])
    if smoke:
        code, out = _run(base + ["--", "--smoke-test", f"--smoke-speed={smoke_speed}"], root, 600)
        for block in _error_blocks(out):
            report.error("E004", "smoke", 0, block)
        if code != 0 or "SMOKE TEST PASSED" not in out:
            tail = " | ".join(out.strip().splitlines()[-3:])
            report.error("E004", "smoke", 0, f"smoke play-through failed (exit {code}): {tail}")
        else:
            for line in out.splitlines():
                if line.startswith("[smoke]") and "scored" in line:
                    report.info("E004", "smoke", 0, line)


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("project", nargs="?", default=None, help="project directory (default: auto-detect)")
    parser.add_argument("--godot", help="Godot 4 editor binary for engine checks (or set GODOT)")
    parser.add_argument("--no-engine", action="store_true", help="skip engine checks even if Godot is found")
    parser.add_argument("--tests", action="store_true", help="also run tests/run_tests.gd (needs Godot)")
    parser.add_argument("--smoke", action="store_true", help="also run the automated play-through (needs Godot)")
    parser.add_argument("--smoke-speed", type=float, default=8.0)
    parser.add_argument("--skip-scenes", action="store_true", help="skip validate_scenes checks")
    parser.add_argument("--json", action="store_true", help="machine-readable output")
    parser.add_argument("--strict", action="store_true", help="treat warnings as errors")
    parser.add_argument("--verbose", action="store_true", help="also show notes")
    args = parser.parse_args(argv)

    root = Path(args.project) if args.project else find_project_root(Path.cwd()) or find_project_root(Path(__file__).parent)
    if root is None or not (root / "project.godot").exists():
        print("No project.godot found. Pass the project directory.", file=sys.stderr)
        return 2
    project = GodotProject(root)
    report = Report()
    if project.class_db is None:
        report.warning("P000", "", 0, "tools/godot_classes.json.gz missing: class checks skipped (run tools/update_godot_classes.py)")
    ProjectValidator(project, report).run_static(include_scenes=not args.skip_scenes)

    godot = None if args.no_engine else find_godot(args.godot)
    if godot:
        if report.count("error"):
            report.info("E000", "", 0, "engine checks skipped because static checks found errors")
        else:
            run_engine_checks(godot, project.root, report, args.tests, args.smoke, args.smoke_speed)
    elif args.tests or args.smoke or args.godot:
        report.error("E000", "", 0, "Godot binary not found: pass --godot PATH or set GODOT")
    else:
        report.info("E000", "", 0, "engine checks skipped (no Godot binary; pass --godot PATH)")

    if args.json:
        print(report.to_json())
    else:
        report.print("validate_project", verbose=args.verbose)
    return report.exit_code(args.strict)


if __name__ == "__main__":
    sys.exit(main())
