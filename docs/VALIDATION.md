# Project validation

Two Python tools check the Godot project so broken scenes, typos and Android export mistakes are
caught before they reach a phone. They need only Python 3.9+ (no packages). Engine checks also
need a Godot 4.8 binary.

```bash
python3 tools/validate_scenes.py                  # scenes and resources only
python3 tools/validate_project.py                 # everything static (includes the scene checks)
python3 tools/validate_project.py --godot /path/to/godot --tests --smoke   # + engine checks
```

Options for both: `--json` (machine-readable), `--strict` (warnings fail too), `--verbose`
(also show notes). `validate_scenes.py --files scenes/a.tscn` checks only the files you name.
Exit code 0 = OK, 1 = problems found, 2 = bad usage. You can set `GODOT=/path/to/godot` instead of
passing `--godot`.

## Recommended routine

| When | Command | Time |
| --- | --- | --- |
| Before every commit | `python3 tools/validate_project.py` | ~1 s |
| Before a build, or after big changes | `... --godot $GODOT --tests --smoke` | ~1 min |
| Automatically on every push | GitHub Actions (`.github/workflows/validate.yml`) | ~3 min |

To run the fast check on every commit, save this as `.git/hooks/pre-commit` and make it executable:

```bash
#!/bin/sh
exec python3 tools/validate_project.py --no-engine
```

## Scene checks (`validate_scenes.py`, codes S…)

| Code | Catches |
| --- | --- |
| S001 | Not a Godot 4 file (`format=3`), unknown section, unclosed quote or bracket |
| S002 | `ext_resource` with a missing file, **wrong letter case** (works on Windows, breaks on Android), duplicate id or stale uid |
| S003 | `sub_resource` with a missing or duplicate id, or an unknown type |
| S004 | `ExtResource("x")` / `SubResource("x")` pointing to an id that doesn't exist |
| S005 | Unused resources (warning) |
| S006 | Broken node tree: no root, parent path not found, duplicate sibling names, invalid names |
| S007 | Unknown or abstract node class (typo such as `Sprite2d`) |
| S008 | Script missing, or written for another node type (a `Control` script on a `Node2D`) |
| S009 | Signal connection to a missing node, signal or method |
| S010 | `$Path`, `%Unique` or `get_node("…")` in a script that doesn't exist in the scene the script is attached to |
| S011 | Two nodes with the same `%UniqueName` in one scene |
| S012 | Scenes that instance each other in a loop |
| S013 | Property the node class doesn't have (warning; usually a typo) |
| S014 | Duplicate node `unique_id` |
| S015 | `load_steps` doesn't match the resource count (warning) |
| S016 | `_on_…` handler that nothing connects, so the button does nothing (warning) |

Nodes created at runtime can't be found statically: add `# validate:ignore` at the end of that
script line to skip it.

## Project checks (`validate_project.py`, codes P… and E…)

| Code | Catches |
| --- | --- |
| P001 | `project.godot` missing, unreadable or not Godot 4 |
| P002 | Missing name, main scene or icon; wrong Godot version; wrong screen orientation |
| P003 | Autoload file missing, not a `Node`, or clashing with a class name |
| P004 | `res://` paths in scripts, scenes, configs and JSON that don't exist (or differ only in letter case) |
| P005 | GDScript: Godot 3 syntax, mixed tabs/spaces, duplicate `class_name`, `class_name` hiding an engine class, unknown `extends` |
| P006 | `Input.is_action_…("name")` for an action that isn't in the Input Map |
| P007 | JSON files that don't parse |
| P008 | Game data: poses that use non-body bones (face/fingers), duplicate ids, bad tiers or angles; songs pointing to missing audio |
| P009 | **Body-only tracking policy:** the MediaPipe landmark lists in the game, the Android plugin and the PC bridge must be identical and contain no face (0–10) or finger (17–22) landmarks |
| P010 | Android export: camera permission, package name, Gradle build for plugins, arm64, min SDK 24, target SDK 36 (Play requirement), non-resource files (`data/*.json`) missing from the APK, keystore passwords committed |
| P011 | Editor plugins: `plugin.cfg`, `@tool`, `EditorPlugin`; Android AAR not built yet (warning); Gradle and export-plugin dependency versions out of sync |
| P012 | Mobile rendering: Forward+ on phones (warning), ETC2/ASTC texture compression off |
| P013 | Two files with the same uid (copied files), orphaned `.uid` files |
| P014 | `GameState.something` / `ClassName.something` that the script doesn't declare. Godot only reports this for autoloads when the line runs, so it's easy to ship by accident |
| E001 | Errors during a headless import |
| E002 | A script, scene or resource that fails to load or instantiate in the engine (`tools/engine_check.gd`, with autoloads active) |
| E003 | Unit test failures (`--tests`) |
| E004 | The automated play-through fails (`--smoke`): menu → song select → VS CPU → results → 2-player battle → challenge code round-trip |

## Project rules

`tools/validation_rules.json` holds the rules specific to this game: Godot version, orientation,
required permissions, SDK levels, the allowed bones and landmarks, the files whose landmark lists
must stay in sync, and the paths to ignore. Change the rules there, not in the Python code.

When Godot is updated, regenerate the engine class list the checks use:

```bash
python3 tools/update_godot_classes.py --godot /path/to/new/godot
```

## Testing the validators

`tools/tests/test_validators.py` builds a small valid project in a temporary folder, breaks one
thing per test, and checks that the right code is reported. It also checks that this game has
no errors. Run it with `python3 -m unittest discover -s tools/tests -v` (set `GODOT` to include
the engine tests).
