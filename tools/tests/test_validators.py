#!/usr/bin/env python3
"""Self-tests for tools/validate_project.py and tools/validate_scenes.py.

Each test writes a tiny, valid Godot project to a temp folder, breaks one thing, and checks
that the validators report exactly that problem (and that the intact project is clean).

    python3 -m unittest discover -s tools/tests -v
Set GODOT=/path/to/godot to also run the engine-check tests.
"""
from __future__ import annotations

import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
REPO = TOOLS.parent
sys.path.insert(0, str(TOOLS))

from godot_files import GodotProject, Report, parse_gdscript, parse_resource_text, string_value  # noqa: E402
from validate_project import ProjectValidator, run_engine_checks  # noqa: E402
from validate_scenes import validate_scenes  # noqa: E402

PROJECT_GODOT = """config_version=5

[application]

config/name="Fixture"
run/main_scene="res://main.tscn"
config/features=PackedStringArray("4.8", "GL Compatibility")

[autoload]

Globals="*res://globals.gd"

[input]

jump={
"deadzone": 0.5,
"events": []
}

[rendering]

renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"
textures/vram_compression/import_etc2_astc=true
"""

GLOBALS_GD = """extends Node

signal score_changed(value: int)

enum Level { EASY, HARD }
const MAX_LIVES := 3
var score := 0


func add(points: int) -> void:
	score += points
	score_changed.emit(score)
"""

MAIN_GD = """extends Control

const DATA_PATH := "res://data.json"

@onready var label: Label = $Panel/Label
@onready var button: Button = %StartButton


func _ready() -> void:
	label.text = str(Globals.MAX_LIVES) + " # not a comment"
	var ratio := 7 % 3
	if Input.is_action_pressed("jump") and ratio > 0:
		Globals.add(1)
	print(Globals.Level.HARD, NOTIFICATION_READY)


func _on_start_pressed() -> void:
	print(Helper.greet())
"""

HELPER_GD = """class_name Helper
extends RefCounted


static func greet() -> String:
	return "hi"
"""

MAIN_TSCN = """[gd_scene format=3 uid="uid://bfixturemain01"]

[ext_resource type="Script" path="res://main.gd" id="1_main"]
[ext_resource type="PackedScene" path="res://item.tscn" id="2_item"]

[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_1"]
bg_color = Color(1, 0, 0, 1)

[node name="Main" type="Control"]
layout_mode = 3
anchors_preset = 15
script = ExtResource("1_main")

[node name="Panel" type="Panel" parent="."]
layout_mode = 0
theme_override_styles/panel = SubResource("StyleBoxFlat_1")

[node name="Label" type="Label" parent="Panel"]
layout_mode = 0
text = "Hello"

[node name="StartButton" type="Button" parent="."]
unique_name_in_owner = true
layout_mode = 0
text = "Start"

[node name="Item" parent="." instance=ExtResource("2_item")]

[connection signal="pressed" from="StartButton" to="." method="_on_start_pressed"]
"""

ITEM_TSCN = """[gd_scene format=3 uid="uid://bfixtureitem01"]

[node name="Item" type="Node2D"]

[node name="Sprite" type="Sprite2D" parent="."]
"""

EXPORT_PRESETS = """[preset.0]

name="Android"
platform="Android"
runnable=true
include_filter="*.json"
exclude_filter=""

[preset.0.options]

gradle_build/use_gradle_build=false
gradle_build/min_sdk="24"
gradle_build/target_sdk="35"
architectures/arm64-v8a=true
package/unique_name="com.example.fixture"
permissions/camera=true
"""

BASE_FILES = {
    "project.godot": PROJECT_GODOT,
    "globals.gd": GLOBALS_GD,
    "main.gd": MAIN_GD,
    "helper.gd": HELPER_GD,
    "main.tscn": MAIN_TSCN,
    "item.tscn": ITEM_TSCN,
    "data.json": '{"ok": true}\n',
    "tools/validation_rules.json": '{"android": false}\n',
}

ANDROID_RULES = """{
  "android": true,
  "required_android_permissions": ["camera"],
  "android_min_sdk": 24,
  "android_min_target_sdk": 35,
  "allowed_mediapipe_landmarks": [11, 12, 13, 14, 15, 16, 23, 24],
  "landmark_sync": [
    {"file": "body.gd", "name": "LANDMARKS"},
    {"file": "native/Tracker.kt", "name": "LANDMARKS"}
  ],
  "allowed_bones": ["torso", "l_upper_arm"],
  "pose_data": "poses.json"
}
"""


class FixtureCase(unittest.TestCase):
    """Builds a fresh copy of the fixture project for every test."""

    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="godot_fixture_"))
        self.files = dict(BASE_FILES)

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def change(self, path: str, old: str, new: str) -> None:
        self.assertIn(old, self.files[path], f"fixture text not found in {path}")
        self.files[path] = self.files[path].replace(old, new, 1)

    def write(self) -> Path:
        for rel, text in self.files.items():
            target = self.tmp / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")
        return self.tmp

    def scenes(self) -> Report:
        report = Report()
        validate_scenes(GodotProject(self.write()), report)
        return report

    def project(self) -> Report:
        report = Report()
        ProjectValidator(GodotProject(self.write()), report).run_static(include_scenes=True)
        return report

    def assertCode(self, report: Report, code: str, severity: str = "error", text: str = "") -> None:
        hits = [i for i in report.issues if i.code == code and i.severity == severity and text in i.message]
        listing = "\n".join(f"{i.severity} {i.code} {i.file}:{i.line} {i.message}" for i in report.issues)
        self.assertTrue(hits, f"expected {severity} {code} {text!r}; got:\n{listing or '(nothing)'}")

    def assertClean(self, report: Report) -> None:
        bad = [i for i in report.issues if i.severity in ("error", "warning")]
        self.assertFalse(bad, "\n".join(f"{i.severity} {i.code} {i.file}:{i.line} {i.message}" for i in bad))


class FixtureBaseline(FixtureCase):
    def test_intact_fixture_is_clean(self):
        self.assertClean(self.project())

    def test_intact_android_fixture_is_clean(self):
        self.add_android()
        self.assertClean(self.project())

    def add_android(self) -> None:
        self.files["tools/validation_rules.json"] = ANDROID_RULES
        self.files["export_presets.cfg"] = EXPORT_PRESETS
        self.files["body.gd"] = "class_name BodyDef\nextends RefCounted\n\nconst LANDMARKS: Array[int] = [11, 12, 23, 24]\n"
        self.files["native/.gdignore"] = ""
        self.files["native/Tracker.kt"] = "object Tracker {\n    val LANDMARKS = intArrayOf(11, 12, 23, 24)\n}\n"
        self.files["poses.json"] = ('{"poses": [{"id": "up", "tier": 1, "bones": {"torso": 0, "l_upper_arm": 10}, '
                                    '"mirror_id": "up_m"}]}\n')


class SceneChecks(FixtureCase):
    def test_godot3_format(self):
        self.change("item.tscn", "format=3", "format=2")
        self.assertCode(self.scenes(), "S001")

    def test_missing_ext_resource_file(self):
        self.change("main.tscn", 'path="res://item.tscn"', 'path="res://items/item.tscn"')
        self.assertCode(self.scenes(), "S002", text="missing file")

    def test_wrong_letter_case(self):
        self.change("main.tscn", 'path="res://item.tscn"', 'path="res://Item.tscn"')
        self.assertCode(self.scenes(), "S002", text="letter case")

    def test_undefined_ext_resource_id(self):
        self.change("main.tscn", 'script = ExtResource("1_main")', 'script = ExtResource("9_nope")')
        self.assertCode(self.scenes(), "S004")

    def test_unused_sub_resource_warns(self):
        self.change("main.tscn", 'theme_override_styles/panel = SubResource("StyleBoxFlat_1")\n', "")
        self.assertCode(self.scenes(), "S005", severity="warning")

    def test_missing_parent(self):
        self.change("main.tscn", 'parent="Panel"', 'parent="Panle"')
        self.assertCode(self.scenes(), "S006", text="parent")

    def test_duplicate_sibling(self):
        self.change("main.tscn", '[node name="StartButton"', '[node name="Panel"')
        self.assertCode(self.scenes(), "S006", text="duplicate")

    def test_unknown_node_type(self):
        self.change("item.tscn", 'type="Sprite2D"', 'type="Sprite2d"')
        self.assertCode(self.scenes(), "S007")

    def test_script_on_wrong_node_type(self):
        self.change("item.tscn", '[gd_scene format=3 uid="uid://bfixtureitem01"]\n',
                    '[gd_scene format=3 uid="uid://bfixtureitem01"]\n\n'
                    '[ext_resource type="Script" path="res://main.gd" id="1_s"]\n')
        self.change("item.tscn", '[node name="Item" type="Node2D"]\n', '[node name="Item" type="Node2D"]\nscript = ExtResource("1_s")\n')
        self.assertCode(self.scenes(), "S008", text="Control")

    def test_connection_to_missing_method(self):
        self.change("main.tscn", 'method="_on_start_pressed"', 'method="_on_start_presed"')
        self.assertCode(self.scenes(), "S009", text="_on_start_presed")

    def test_connection_to_missing_signal(self):
        self.change("main.tscn", 'signal="pressed"', 'signal="clicked"')
        self.assertCode(self.scenes(), "S009", text="clicked")

    def test_script_dollar_path_missing(self):
        self.change("main.tscn", '[node name="Label" type="Label" parent="Panel"]', '[node name="Title" type="Label" parent="Panel"]')
        self.assertCode(self.scenes(), "S010", text="Panel/Label")

    def test_script_unique_name_missing(self):
        self.change("main.tscn", "unique_name_in_owner = true\n", "")
        self.assertCode(self.scenes(), "S010", text="%StartButton")

    def test_validate_ignore_comment(self):
        self.change("main.tscn", "unique_name_in_owner = true\n", "")
        self.change("main.gd", "@onready var button: Button = %StartButton", "@onready var button: Button = %StartButton  # validate:ignore")
        report = self.scenes()
        self.assertFalse(report.has_code("S010"))

    def test_duplicate_unique_names(self):
        self.change("main.tscn", "[node name=\"Item\" parent=", "[node name=\"Other\" type=\"Button\" parent=\".\"]\n"
                    "unique_name_in_owner = true\n\n[node name=\"StartButton\" type=\"Button\" parent=\"Panel\"]\n"
                    "unique_name_in_owner = true\n\n[node name=\"Item\" parent=")
        self.assertCode(self.scenes(), "S011")

    def test_instancing_cycle(self):
        self.change("item.tscn", '[gd_scene format=3 uid="uid://bfixtureitem01"]\n',
                    '[gd_scene format=3 uid="uid://bfixtureitem01"]\n\n'
                    '[ext_resource type="PackedScene" path="res://main.tscn" id="1_m"]\n')
        self.change("item.tscn", '[node name="Sprite" type="Sprite2D" parent="."]',
                    '[node name="Loop" parent="." instance=ExtResource("1_m")]')
        self.assertCode(self.scenes(), "S012")

    def test_unknown_property_warns(self):
        self.change("main.tscn", 'text = "Hello"', 'txet = "Hello"')
        self.assertCode(self.scenes(), "S013", severity="warning", text="txet")

    def test_unconnected_handler_warns(self):
        self.files["main.gd"] += "\n\nfunc _on_quit_pressed() -> void:\n\tget_tree().quit()\n"
        self.assertCode(self.scenes(), "S016", severity="warning", text="_on_quit_pressed")

    def test_handler_connected_in_code_is_fine(self):
        self.files["main.gd"] += ("\n\nfunc _enter_tree() -> void:\n\tbutton_down.connect(_on_down)\n"
                                  "\n\nfunc _on_down() -> void:\n\tpass\n")
        self.assertFalse(self.scenes().has_code("S016"))

    def test_unclosed_value(self):
        self.change("main.tscn", 'text = "Hello"', 'text = "Hello')
        self.assertCode(self.scenes(), "S001")


class ProjectChecks(FixtureCase):
    def test_not_godot4(self):
        self.change("project.godot", "config_version=5", "config_version=4")
        self.assertCode(self.project(), "P001")

    def test_main_scene_missing(self):
        self.change("project.godot", 'run/main_scene="res://main.tscn"', 'run/main_scene="res://menu.tscn"')
        self.assertCode(self.project(), "P002")

    def test_autoload_missing(self):
        self.change("project.godot", 'Globals="*res://globals.gd"', 'Globals="*res://global.gd"')
        self.assertCode(self.project(), "P003")

    def test_autoload_must_be_node(self):
        self.change("globals.gd", "extends Node", "extends RefCounted")
        self.assertCode(self.project(), "P003", text="must extend Node")

    def test_missing_preload(self):
        self.change("main.gd", "func _ready() -> void:\n", "func _ready() -> void:\n\tvar s := preload(\"res://nope.tscn\")\n")
        self.assertCode(self.project(), "P004", text="res://nope.tscn")

    def test_godot3_syntax(self):
        self.change("main.gd", "@onready var label", "onready var label")
        self.assertCode(self.project(), "P005", text="onready")

    def test_mixed_indentation(self):
        self.change("main.gd", "\t\tGlobals.add(1)", "        Globals.add(1)")
        self.assertCode(self.project(), "P005", text="indentation")

    def test_duplicate_class_name(self):
        self.files["helper2.gd"] = HELPER_GD
        self.assertCode(self.project(), "P005", text="also declared")

    def test_class_name_hides_engine_class(self):
        self.change("helper.gd", "class_name Helper", "class_name Timer")
        self.assertCode(self.project(), "P005", text="engine class")

    def test_unknown_input_action(self):
        self.change("main.gd", 'is_action_pressed("jump")', 'is_action_pressed("jmup")')
        self.assertCode(self.project(), "P006", text="jmup")

    def test_bad_json(self):
        self.files["data.json"] = '{"ok": true,}\n'
        self.assertCode(self.project(), "P007")

    def test_duplicate_uid(self):
        self.files["item2.tscn"] = ITEM_TSCN
        self.assertCode(self.project(), "P013", text="uid://bfixtureitem01")

    def test_orphan_uid_file(self):
        self.files["gone.gd.uid"] = "uid://cgone0000001\n"
        self.assertCode(self.project(), "P013", severity="warning")

    def test_unknown_autoload_member(self):
        self.change("main.gd", "Globals.add(1)", "Globals.add_points(1)")
        self.assertCode(self.project(), "P014", text="add_points")

    def test_unknown_class_member(self):
        self.change("main.gd", "Helper.greet()", "Helper.great()")
        self.assertCode(self.project(), "P014", text="great")

    def test_scene_checks_included(self):
        self.change("item.tscn", 'type="Sprite2D"', 'type="Sprite2d"')
        self.assertCode(self.project(), "S007")

    def test_songs(self):
        self.files["tools/validation_rules.json"] = '{"songs_data": "songs.json"}'
        song = '[{"id": "a", "title": "A", "path": "res://music/a.mp3", "bpm": 120%s}]'
        self.files["songs.json"] = song % ""
        self.assertCode(self.project(), "P008", text="not found")
        self.files["songs.json"] = song % (', "download": "https://a.b/a.mp3", "sha256": "' + "0" * 64 + '"')
        report = self.project()
        self.assertEqual([i.message for i in report.issues if i.severity == "error"], [])
        self.assertCode(report, "P008", severity="info", text="not downloaded")
        self.files["songs.json"] = song % ', "download": "http://a.b/a.mp3"'
        self.assertCode(self.project(), "P008", text="https")
        self.files["songs.json"] = song % ', "record_sound": true'
        self.assertCode(self.project(), "P008", text="needs a license")
        self.files["songs.json"] = song % ', "license": "Mine", "record_sound": "false"'
        self.assertCode(self.project(), "P008", text="true or false")


class AndroidChecks(FixtureCase):
    def setUp(self) -> None:
        super().setUp()
        FixtureBaseline.add_android(self)  # type: ignore[arg-type]

    def test_camera_permission_required(self):
        self.change("export_presets.cfg", "permissions/camera=true", "permissions/camera=false")
        self.assertCode(self.project(), "P010", text="camera")

    def test_data_file_not_exported(self):
        self.change("export_presets.cfg", 'include_filter="*.json"', 'include_filter=""')
        self.assertCode(self.project(), "P010", text="res://data.json")

    def test_bad_package_name(self):
        self.change("export_presets.cfg", 'com.example.fixture', 'com.example.my-game')
        self.assertCode(self.project(), "P010", text="package")

    def test_target_sdk_too_low(self):
        self.change("export_presets.cfg", 'target_sdk="35"', 'target_sdk="33"')
        self.assertCode(self.project(), "P010", text="target_sdk")

    def test_committed_keystore_password_warns(self):
        self.files["export_presets.cfg"] += 'keystore/release_password="hunter2"\n'
        self.assertCode(self.project(), "P010", severity="warning", text="keystore")

    def test_face_bone_rejected(self):
        self.change("poses.json", '"torso": 0', '"nose": 0')
        self.assertCode(self.project(), "P008", text="nose")

    def test_landmark_lists_must_match(self):
        self.change("native/Tracker.kt", "intArrayOf(11, 12, 23, 24)", "intArrayOf(11, 12, 24, 23)")
        self.assertCode(self.project(), "P009", text="differs")

    def test_face_landmark_rejected(self):
        self.change("body.gd", "[11, 12, 23, 24]", "[0, 11, 12, 23, 24]")
        self.assertCode(self.project(), "P009", text="face")

    def test_etc2_required(self):
        self.change("project.godot", "import_etc2_astc=true", "import_etc2_astc=false")
        self.assertCode(self.project(), "P012")


class ParserTests(unittest.TestCase):
    def test_multiline_values_and_comments(self):
        sections, errors = parse_resource_text('a=1\n\n[s]\nb={\n"x": "y ; not a comment"\n}\nc="q\\"uote" ; comment\n')
        self.assertEqual(errors, [])
        self.assertEqual(sections[1].props["b"], '{\n"x": "y ; not a comment"\n}')
        self.assertEqual(string_value(sections[1].props["c"]), 'q"uote')

    def test_gdscript_strings_comments_and_modulo(self):
        info = parse_gdscript('extends Node\n\nfunc f():\n\tvar a = "#x $Fake %Fake"  # $Real\n'
                              '\tvar b = 5 % c\n\tvar d = %Unique\n\tvar e = $"Path With Space"\n')
        refs = [(kind, path) for _, kind, path in info.node_refs]
        self.assertEqual(refs, [("%", "Unique"), ("$", "Path With Space")])

    def test_gdscript_multiline_string_keeps_line_numbers(self):
        info = parse_gdscript('extends Node\nconst T = """a\nb\nc"""\nfunc g():\n\tpass\n')
        self.assertEqual(info.functions["g"], 5)


class RealProject(unittest.TestCase):
    """The actual game must stay clean."""

    def test_project_has_no_errors(self):
        report = Report()
        ProjectValidator(GodotProject(REPO), report).run_static(include_scenes=True)
        errors = [f"{i.code} {i.file}:{i.line} {i.message}" for i in report.issues if i.severity == "error"]
        self.assertEqual(errors, [])


@unittest.skipUnless(os.environ.get("GODOT"), "set GODOT=/path/to/godot to run engine checks")
class EngineChecks(FixtureCase):
    def test_parse_error_is_reported(self):
        self.files["tools/engine_check.gd"] = (TOOLS / "engine_check.gd").read_text(encoding="utf-8")
        self.change("helper.gd", 'return "hi"', "return undefined_thing_xyz")
        root = self.write()
        report = Report()
        run_engine_checks(os.environ["GODOT"], root, report, tests=False, smoke=False, smoke_speed=8)
        self.assertCode(report, "E002", text="helper.gd")

    def test_clean_fixture_passes(self):
        self.files["tools/engine_check.gd"] = (TOOLS / "engine_check.gd").read_text(encoding="utf-8")
        report = Report()
        run_engine_checks(os.environ["GODOT"], self.write(), report, tests=False, smoke=False, smoke_speed=8)
        self.assertEqual([i.message for i in report.issues if i.severity == "error"], [])


if __name__ == "__main__":
    unittest.main()
