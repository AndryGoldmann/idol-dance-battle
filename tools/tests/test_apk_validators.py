#!/usr/bin/env python3
"""Self-tests for validate_scripts.py, validate_camera.py, validate_bones.py and
validate_screens.py: each test breaks one thing and expects exactly that problem.

    python3 -m unittest discover -s tools/tests -v
"""
from __future__ import annotations

import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
REPO = TOOLS.parent
sys.path.insert(0, str(TOOLS))

import validate_bones  # noqa: E402
from apk_tools import Apk, elf_page_size, manifest_strings  # noqa: E402
from godot_files import GodotProject, Report  # noqa: E402
from validate_camera import CameraValidator  # noqa: E402
from validate_languages import validate_languages  # noqa: E402
from validate_screens import check_screens  # noqa: E402
from validate_scripts import validate_scripts  # noqa: E402

KT = "android_plugin/plugin/src/main/java/com/idoldancebattle/pose/"
PRESET = '''[preset.0]

name="Android"
platform="Android"
include_filter="data/*.json"
exclude_filter="tests/*, tools/*"
'''


def fake_elf(page_size: int) -> bytes:
    """A 64-bit ELF header with one loadable part aligned to page_size."""
    elf = bytearray(64 + 56)
    elf[:5] = b"\x7fELF\x02"
    struct.pack_into("<Q", elf, 32, 64)
    struct.pack_into("<HH", elf, 54, 56, 1)
    struct.pack_into("<I", elf, 64, 1)
    struct.pack_into("<Q", elf, 64 + 48, page_size)
    return bytes(elf)


class Base(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)

    def write(self, rel: str, text: str) -> None:
        p = self.root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")

    def copy(self, *rels: str) -> None:
        for rel in rels:
            p = self.root / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            shutil.copytree(REPO / rel, p) if (REPO / rel).is_dir() else shutil.copy(REPO / rel, p)

    def edit(self, rel: str, old: str, new: str) -> None:
        p = self.root / rel
        text = p.read_text(encoding="utf-8")
        self.assertIn(old, text)
        p.write_text(text.replace(old, new, 1), encoding="utf-8")

    def assert_codes(self, report: Report, *codes: str) -> None:
        got = sorted({i.code for i in report.issues if i.severity != "info"})
        self.assertEqual(got, sorted(codes), report.to_json())


class ScriptTests(Base):
    def check(self, body: str, *codes: str) -> None:
        self.write("project.godot", "config_version=5\n")
        self.write("export_presets.cfg", PRESET)
        self.write("data/a.json", "{}")
        self.write("game.gd", body)
        report = Report()
        validate_scripts(GodotProject(self.root), report)
        self.assert_codes(report, *codes)

    def test_clean_script(self):
        self.check('extends Node\nfunc f():\n\tFileAccess.open("res://data/a.json", FileAccess.READ)\n'
                   '\tFileAccess.open("user://x", FileAccess.WRITE)\n\tload("res://a.png")\n'
                   '\t# OS.execute("rm")\n\tif OS.get_name() == "Windows":\n\t\tOS.execute("x", [])\n')

    def test_write_to_res(self):
        self.check('func f():\n\tFileAccess.open("res://save.json", FileAccess.WRITE)\n', "A001")

    def test_files_left_out(self):
        self.check('const A := preload("res://tests/a.gd")\n', "A002")
        self.check('func f():\n\tFileAccess.open("res://notes.txt", FileAccess.READ)\n', "A002")

    def test_imported_source(self):
        self.check('func f():\n\tFileAccess.get_file_as_bytes("res://icon.png")\n', "A003")

    def test_desktop_only(self):
        self.check('func f():\n\tOS.execute("ls", [])\n', "A004")

    def test_pc_path_listing_plugin_editor_and_frame_io(self):
        self.check('const P := "/home/me/x.ogg"\n', "A005")
        self.check('func f():\n\tDirAccess.open("res://data")\n', "A006")
        self.check('func f():\n\tEngine.get_singleton("IdolPose")\n', "A007")
        self.check('func f():\n\tEditorInterface.get_base_control()\n', "A008")
        self.check('func _process(_d):\n\tFileAccess.open("user://log", FileAccess.READ)\n', "A009")

    def test_ads_only_from_the_button(self):
        self.write("tools/validation_rules.json", '{"ads_only_in": ["menu.gd"]}')
        self.write("menu.gd", "extends Node\nfunc _on_watch_pressed():\n\tAdService.show_ad()\n")
        self.check("extends Node\n")
        self.check("extends Node\nfunc _on_x_pressed():\n\tAdService.show_ad()\n", "A011")
        self.check("extends Node\nfunc _on_x_pressed():\n\t_plugin.call(\"showRewardedAd\")\n", "A011")
        self.write("menu.gd", "extends Node\nvar _ads := AdService.new()\nfunc _on_ok_pressed():\n\t_ads.show_ad()\n")
        self.check("extends Node\n")
        self.write("menu.gd", "extends Node\nvar _ads := AdService.new()\nfunc _process(_d):\n\t_ads.show_ad()\n")
        self.check("extends Node\n", "A011")
        self.write("menu.gd", "extends Node\nfunc _ready():\n\tAdService.show_ad()\n")
        self.check("extends Node\n", "A011")

    def test_apk_content(self):
        self.write("project.godot", "config_version=5\n")
        self.write("export_presets.cfg", PRESET)
        self.write("data/a.json", "{}")
        self.write("game.gd", "extends Node\n")
        self.write("menu.tscn", "")
        for names, codes in ((["game.gdc", "menu.tscn.remap", "data/a.json"], []), (["game.gdc", "menu.tscn.remap"], ["A010"])):
            apk = self.root / "g.apk"
            with zipfile.ZipFile(apk, "w") as z:
                for n in names:
                    z.writestr("assets/" + n, "x")
            report = Report()
            validate_scripts(GodotProject(self.root), report, Apk(apk))
            self.assert_codes(report, *codes)


class CameraTests(Base):
    def setUp(self):
        super().setUp()
        self.copy("project.godot", "android_plugin/plugin/src", "addons/idol_pose/bin", "autoload", "scripts",
                  "tools/pose_bridge.py", "tools/video_to_dance.py")

    def check(self, *codes: str) -> None:
        report = Report()
        CameraValidator(GodotProject(self.root), report).run(None)
        self.assert_codes(report, *codes)

    def test_intact(self):
        self.check()

    def test_ad_ids(self):
        bin_dir = self.root / "addons/idol_pose/bin"
        debug, release = bin_dir / "IdolPose-debug.aar", bin_dir / "IdolPose-release.aar"
        saved = release.read_bytes()
        shutil.copy(debug, release)  # Test IDs in a release build.
        self.check("C012")
        debug.write_bytes(saved)     # Real IDs in a debug build too.
        self.check("C012")

    def test_method_contract(self):
        self.edit("scripts/platform/video_importer.gd", '"cancelVideoImport"', '"cancelVideo"')
        self.check("C001")

    def test_argument_count(self):
        self.edit("scripts/providers/android_pose_provider.gd", '"startTracking", use_front_camera, preview_width', '"startTracking", use_front_camera')
        self.check("C001")

    def test_not_exposed(self):
        self.edit(KT + "IdolPosePlugin.kt", "@UsedByGodot\n    fun getLatestPose", "fun getLatestPose")
        self.check("C001")

    def test_signals(self):
        self.edit("scripts/platform/video_importer.gd", "func _on_status(state: String, detail: String)", "func _on_status(state: String)")
        self.check("C002")

    def test_signal_not_registered(self):
        self.edit(KT + "IdolPosePlugin.kt", "recorderSignal, videoSignal, adSignal)", "recorderSignal, adSignal)")
        self.check("C002")

    def test_landmarks(self):
        self.edit(KT + "IdolPosePlugin.kt", "intArrayOf(11, 12", "intArrayOf(12, 11")
        self.check("C003")

    def test_mirror(self):
        text = (self.root / KT / "PoseTracker.kt").read_text(encoding="utf-8")
        flipped = re.sub(r"\b1f\s*-\s*(\w+\.x\(\))", r"\1", text, count=1)
        self.assertNotEqual(text, flipped)
        (self.root / KT / "PoseTracker.kt").write_text(flipped, encoding="utf-8")
        self.check("C004")

    def test_manifest(self):
        self.edit("android_plugin/plugin/src/main/AndroidManifest.xml", "android.permission.CAMERA", "android.permission.CAMRA")
        self.check("C005")

    def test_stale_aar(self):
        self.edit(KT + "IdolPosePlugin.kt", "    @UsedByGodot\n    fun cancelVideoImport", "    @UsedByGodot\n    fun brandNew() {}\n\n    @UsedByGodot\n    fun cancelVideoImport")
        self.check("C006")

    def test_native_libraries(self):
        def lib_problems(*libs: tuple[str, int]) -> list[str]:
            apk = self.root / "libs.apk"
            with zipfile.ZipFile(apk, "w") as z:
                for lib, page_size in libs:
                    z.writestr(f"lib/arm64-v8a/{lib}", fake_elf(page_size))
            report = Report()
            CameraValidator(GodotProject(self.root), report).run(Apk(apk))
            return sorted(i.code for i in report.issues if i.severity != "info" and ".so" in i.message)

        godot = ("libgodot_android.so", 16384)
        self.assertEqual(lib_problems(godot, ("libmediapipe_tasks_jni.so", 16384)), [])  # MediaPipe 0.10.33+
        self.assertEqual(lib_problems(godot, ("libmediapipe_tasks_vision_jni.so", 4096)), ["C011"])  # 0.10.21
        self.assertEqual(lib_problems(godot), ["C010"])


class BoneTests(Base):
    def setUp(self):
        super().setUp()
        self.copy("project.godot", "scripts/core/body.gd", "data/poses.json")

    def frames(self, n=30):
        import math
        still = [(.4, .3), (.6, .3), (.35, .42), (.65, .42), (.35, .54), (.65, .54), (.45, .5), (.55, .5), (.45, .7),
                 (.55, .7), (.45, .88), (.55, .88), (.45, .9), (.55, .9), (.42, .91), (.58, .91)]
        return [[i / 15, 0.75] + [v for x, y in still for v in (x + .02 * math.sin(i / 5), y, 1.0)] for i in range(n)]

    def dance(self, frames, **extra):
        joints = ["L_SHOULDER", "R_SHOULDER", "L_ELBOW", "R_ELBOW", "L_WRIST", "R_WRIST", "L_HIP", "R_HIP", "L_KNEE",
                  "R_KNEE", "L_ANKLE", "R_ANKLE", "L_HEEL", "R_HEEL", "L_TOE", "R_TOE"]
        d = {"format": "idol-dance", "version": 1, "track": {"joints": joints, "frames": frames}} | extra
        self.write("d.dance.json", json.dumps(d))
        report = Report()
        validate_bones.check_dance(self.root / "d.dance.json", GodotProject(self.root), report)
        return report

    def test_dance_files(self):
        self.assert_codes(self.dance(self.frames()))
        self.assert_codes(self.dance(self.frames(), format="other"), "B004")
        self.assert_codes(self.dance([f[:-1] for f in self.frames()]), "B004")
        bad = self.frames()
        bad[3][5] = None
        self.assert_codes(self.dance(bad), "B005")
        bad = self.frames()
        bad[4][0] = 0.0
        self.assert_codes(self.dance(bad), "B005")
        bad = self.frames()
        bad[9][2 + 4 * 3] += 0.6
        self.assert_codes(self.dance(bad), "B006")

    def test_body_and_poses(self):
        def run():
            report, project = Report(), GodotProject(self.root)
            validate_bones.check_body(project, report)
            validate_bones.check_poses(project, report)
            return report
        self.assertEqual(run().count("error"), 0)
        self.edit("scripts/core/body.gd", "-1, Joint.L_SHOULDER, Joint.L_ELBOW", "-1, Joint.R_SHOULDER, Joint.L_ELBOW")
        self.edit("data/poses.json", '"l_upper_arm": 192, "l_forearm": 186', '"l_upper_arm": 192, "l_forearm": 12')
        self.assert_codes(run(), "B001", "B002")


class LanguageTests(Base):
    def check(self, *codes: str, script="", ja="%d てん https://a.b/c", **row) -> None:
        self.write("project.godot", "config_version=5\n")
        shutil.rmtree(self.root / "assets", ignore_errors=True)
        self.copy("assets/fonts/idb_ja.ttf")
        key = "%d points https://a.b/c"
        self.write("data/translations.json", json.dumps({
            "languages": [{"code": "en", "name": "English"}, {"code": "ja", "name": "日本語", "font": "res://assets/fonts/idb_ja.ttf"}],
            "keep_english": ["PERFECT"], "strings": {key: {"ja": ja}}}))
        self.write("a.gd", f'extends Label\nfunc f():\n\ttext = tr("{key}") % 3\n{script}')
        report = Report()
        validate_languages(GodotProject(self.root), report)
        self.assert_codes(report, *codes)

    def test_languages(self):
        self.check()
        self.check("T001", ja="")
        self.check("T002", script='\tself.text = "Hello there"\n')
        self.check(script='\tself.text = "PERFECT"\n')
        self.check("T003", ja="%s てん https://a.b/c")
        self.check("T004", ja="%d 龘 https://a.b/c")
        self.check("T006", "T002", script='\tself.text = "Won %d" % 3\n')
        self.check("T008", ja="%d てん https://a.b/d")


class ApkTests(Base):
    def test_binary_formats(self):
        words = ["android.permission.CAMERA", "é"]
        data = b"".join(struct.pack("<H", len(w)) + w.encode("utf-16-le") + b"\0\0" for w in words)
        offsets = struct.pack("<II", 0, len(words[0]) * 2 + 4)
        pool = struct.pack("<HHIIIIII", 1, 28, 28 + 8 + len(data), 2, 0, 0, 36, 0) + offsets + data
        self.assertEqual(manifest_strings(struct.pack("<HHI", 3, 8, 8 + len(pool)) + pool), set(words))
        self.assertEqual(elf_page_size(fake_elf(16384)), 16384)
        self.assertEqual(elf_page_size(fake_elf(4096)), 4096)

    def test_extract_stays_inside(self):
        apk = self.root / "a.apk"
        with zipfile.ZipFile(apk, "w") as z:
            z.writestr("assets/ok.txt", "x")
            z.writestr("assets/../../evil.txt", "x")
        out = self.root / "deep" / "out"
        out.mkdir(parents=True)
        self.assertEqual(Apk(apk).extract_assets(out), 1)
        self.assertFalse((self.root / "evil.txt").exists())


class RepositoryTests(unittest.TestCase):
    """The game itself must be clean."""

    def test_this_game(self):
        project, report = GodotProject(REPO), Report()
        validate_scripts(project, report)
        CameraValidator(project, report).run(None)
        validate_bones.check_body(project, report)
        validate_bones.check_poses(project, report)
        validate_languages(project, report)
        self.assertEqual([i for i in report.issues if i.severity == "error"], [])


@unittest.skipUnless(os.environ.get("GODOT"), "set GODOT to run the engine tests")
class EngineChecksScreens(Base):
    def test_too_wide_screen_is_found(self):
        self.write("project.godot", 'config_version=5\n[application]\nconfig/name="x"\n[autoload]\n'
                                    'GameState="*res://state.gd"\nPoseService="*res://pose.gd"\n')
        self.write("state.gd", "extends Node\nvar songs := []\nvar song := {}\n")
        self.write("pose.gd", "extends Node\nfunc set_source(_i: int) -> void:\n\tpass\n")
        self.write("scenes/settings.tscn", '[gd_scene format=3]\n\n[node name="Root" type="Control"]\n\n'
                   '[node name="Wide" type="Button" parent="."]\noffset_right = 900.0\noffset_bottom = 80.0\n\n'
                   '[node name="Tiny" type="Button" parent="."]\noffset_top = 200.0\noffset_right = 30.0\noffset_bottom = 230.0\n')
        self.copy("tools/layout_check.gd", "scripts/core/i18n.gd", "scripts/ui/message_box.gd", "scenes/components/message_box.tscn")
        self.write("data/translations.json", '{"languages": [{"code": "en", "name": "English"}], "strings": {}}')
        subprocess.run([os.environ["GODOT"], "--headless", "--path", str(self.root), "--import"], capture_output=True, timeout=60)
        report = Report()
        check_screens(os.environ["GODOT"], self.root, report)
        self.assert_codes(report, "L001", "L002")


if __name__ == "__main__":
    unittest.main()
