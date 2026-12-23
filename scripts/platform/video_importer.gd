class_name VideoImporter
extends Node
## Reads a dance video (.mp4 and other phone formats) through the Android plugin: the dancer's
## bones become a BoneTrack and the sound becomes a WAV file. Everything stays on the phone.
## On a PC, tools/video_to_dance.py does the same job. Lives under PoseService.
##
## Switched off: it copies the music out of any video, which doesn't fit a game with licensed
## music. Set ENABLED to true to bring back Dance Maker's "From video" button.

signal progress(fraction: float)
## result: {"track": BoneTrack, "music": path of the WAV file, or "" for a silent video}.
signal finished(result: Dictionary)
signal failed(reason: String)      ## Empty when the player cancelled.

const ENABLED := false
const SINGLETON := "IdolPose"
const WORK_DIR := "user://video_import"
const MIN_BODY_FRAMES := 15        ## One second of dancing at BoneTrack.FPS.

var running := false
var _plugin: Object


func _ready() -> void:
	if OS.get_name() == "Android" and Engine.has_singleton(SINGLETON):
		_plugin = Engine.get_singleton(SINGLETON)
		_plugin.connect("video_import", _on_status)


func is_supported() -> bool:
	return _plugin != null


func start(source: String) -> bool:
	if not ENABLED or _plugin == null or running:
		return false
	running = true
	DirAccess.make_dir_recursive_absolute(WORK_DIR)
	_plugin.call("importVideo", source, ProjectSettings.globalize_path(WORK_DIR))
	return true


func cancel() -> void:
	if running and _plugin != null:
		_plugin.call("cancelVideoImport")


## Name of a picked file as the player knows it ("" if Android doesn't tell).
func display_name(source: String) -> String:
	if _plugin == null or not source.begins_with("content://"):
		return ""
	return str(_plugin.call("getDisplayName", source))


## Deletes the temporary files once the game has copied what it needs.
static func clean_up() -> void:
	if not DirAccess.dir_exists_absolute(WORK_DIR):
		return
	for file in DirAccess.get_files_at(WORK_DIR):
		DirAccess.remove_absolute(WORK_DIR.path_join(file))


func _on_status(state: String, detail: String) -> void:
	match state:
		"progress":
			progress.emit(detail.to_float())
		"done":
			running = false
			var result := read_result(detail)
			if result.has("error"):
				clean_up()
				failed.emit(str(result["error"]))
			else:
				finished.emit(result)
		"cancelled":
			running = false
			failed.emit("")
		"error":
			running = false
			failed.emit(detail if not detail.is_empty() else "This phone can't read that video.")


## Loads what the plugin wrote: {"track", "music"} or {"error"}.
static func read_result(json: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(json) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return {"error": "The video import didn't finish."}
	var info: Dictionary = parser.data
	var track := BoneTrack.from_packets(FileAccess.get_file_as_bytes(str(info.get("bones", ""))).to_float32_array())
	track.source = "video"
	var seen := 0
	for i in track.frame_count():
		if track.frame(i).bone_visible(Body.Bone.TORSO):
			seen += 1
	if seen < MIN_BODY_FRAMES:
		return {"error": "No dancer found. Use a video with one person, seen from head to toe."}
	return {"track": track, "music": str(info.get("music", ""))}
