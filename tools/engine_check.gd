## Loads every script, scene and resource of the project inside the real engine.
##
## Run by tools/validate_project.py (check E002), or by hand:
##     godot --headless --path . -s res://tools/engine_check.gd
## Autoloads are active in this mode, so scripts that use GameState/PoseService compile the
## same way they do in the game (unlike `godot --check-only`, which reports them as unknown).
## Prints "ENGINE_CHECK_FAIL <path> <reason>" per problem and "ENGINE_CHECK_DONE" at the end.
extends SceneTree

const SKIP_DIRS: Array[String] = ["res://.godot", "res://android", "res://builds"]
const SCRIPT_EXT: Array[String] = ["gd"]
const SCENE_EXT: Array[String] = ["tscn", "scn"]
const RESOURCE_EXT: Array[String] = ["tres", "res"]

var _failures := 0
var _checked := 0


func _initialize() -> void:
	var files: Array[String] = []
	_collect("res://", files)
	for path in files:
		var ext := path.get_extension().to_lower()
		if ext in SCRIPT_EXT:
			_check_script(path)
		elif ext in SCENE_EXT:
			_check_scene(path)
		elif ext in RESOURCE_EXT:
			_check_resource(path)
	print("ENGINE_CHECK_DONE checked=%d failures=%d" % [_checked, _failures])
	quit(1 if _failures > 0 else 0)


func _collect(dir_path: String, out: Array[String]) -> void:
	if dir_path in SKIP_DIRS or dir_path.trim_suffix("/") in SKIP_DIRS:
		return
	if FileAccess.file_exists(dir_path.path_join(".gdignore")):
		return
	var dir := DirAccess.open(dir_path)
	if dir == null:
		_fail(dir_path, "cannot open directory")
		return
	for sub in dir.get_directories():
		if not sub.begins_with("."):
			_collect(dir_path.path_join(sub), out)
	for file in dir.get_files():
		out.append(dir_path.path_join(file))


func _fail(path: String, reason: String) -> void:
	_failures += 1
	print("ENGINE_CHECK_FAIL %s %s" % [path, reason])


func _check_script(path: String) -> void:
	_checked += 1
	var script := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE) as Script
	if script == null:
		_fail(path, "script failed to load")
		return
	if not script.can_instantiate():
		_fail(path, "script has errors (see the SCRIPT ERROR lines above)")


func _check_scene(path: String) -> void:
	_checked += 1
	var packed := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_REUSE) as PackedScene
	if packed == null:
		_fail(path, "scene failed to load (missing dependency or parse error)")
		return
	if not packed.can_instantiate():
		_fail(path, "scene cannot be instantiated")
		return
	var node := packed.instantiate()
	if node == null:
		_fail(path, "instantiate() returned null")
		return
	node.free()


func _check_resource(path: String) -> void:
	_checked += 1
	var res := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
	if res == null:
		_fail(path, "resource failed to load")
