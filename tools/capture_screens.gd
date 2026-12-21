## Saves a PNG of each menu screen, for store listings, pitch decks and visual checks.
##
##     godot --path . --rendering-driver opengl3 --resolution 720x1280 \
##         -s res://tools/capture_screens.gd -- --out=/absolute/output/dir
## Needs a display (on a Linux server: xvfb-run). The dance stage and results screens are
## captured during the smoke test instead: `-- --smoke-test --capture-dir=DIR`.
extends SceneTree

const SCREENS: Array[String] = [
	"res://scenes/main_menu.tscn",
	"res://scenes/song_select.tscn",
	"res://scenes/battle_setup.tscn",
	"res://scenes/settings.tscn",
	"res://scenes/dance_maker.tscn",
]
const SETTLE_FRAMES := 45

var _out := ""
var _index := -1
var _frames := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out = arg.get_slice("=", 1)
	if _out.is_empty():
		_out = OS.get_user_data_dir().path_join("screens")
	DirAccess.make_dir_recursive_absolute(_out)
	_next()


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < SETTLE_FRAMES:
		return false
	var image := root.get_texture().get_image()
	var file := _out.path_join("%02d_%s.png" % [_index, SCREENS[_index].get_file().get_basename()])
	if image == null or image.save_png(file) != OK:
		printerr("capture failed: ", file)
	else:
		print("saved ", file)
	return _next()


func _next() -> bool:
	_index += 1
	_frames = 0
	if _index >= SCREENS.size():
		quit()
		return true
	change_scene_to_file(SCREENS[_index])
	return false
