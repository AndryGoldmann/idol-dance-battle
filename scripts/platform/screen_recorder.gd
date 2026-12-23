class_name ScreenRecorder
extends Node
## Built-in screen recorder (Android 10+). Records the game screen and the game's own sound
## into Movies/Idol Dance Battle. Android asks the player for permission every time.
## Songs without cleared rights are recorded without sound (GameState.can_record_sound).
## Lives under the PoseService autoload so it keeps running across scene changes.

signal state_changed(state: String, detail: String)

const SINGLETON := "IdolPose"
const SAVE_FOLDER := "Movies/Idol Dance Battle"
const SILENT_NOTE := "No music in the video: only the game's own ★ songs are recorded with sound."

var recording := false
var with_sound := false  ## Whether the last video was started with the game's sound.
var last_saved := ""
var last_error := ""
var _wanted := false  ## False once the game stopped it, even if Android's answer comes later.
var _plugin: Object


func _ready() -> void:
	if OS.get_name() == "Android" and Engine.has_singleton(SINGLETON):
		_plugin = Engine.get_singleton(SINGLETON)
		_plugin.connect("recorder_status", _on_status)


func is_supported() -> bool:
	return _plugin != null and bool(_plugin.call("isRecorderSupported"))


## Asks Android for permission and starts recording. False if unsupported or already recording.
## sound: record the game's sound too. Only for songs that GameState.can_record_sound() allows.
func start(song_title: String, sound: bool) -> bool:
	if not is_supported() or recording:
		return false
	last_saved = ""
	last_error = ""
	with_sound = sound
	_wanted = true
	_plugin.call("startRecording", video_name(song_title, Time.get_datetime_dict_from_system()), sound)
	return true


func stop() -> void:
	_wanted = false
	if _plugin != null and recording:
		_plugin.call("stopRecording")


## File name for a video, e.g. "IdolDanceBattle_Neon_Heartbeat_20261221_183005".
static func video_name(song_title: String, dt: Dictionary) -> String:
	var clean := ""
	for ch in song_title.strip_edges():
		clean += ch if (ch.is_valid_identifier() or ch.is_valid_int()) else "_"
	while clean.contains("__"):
		clean = clean.replace("__", "_")
	clean = clean.trim_prefix("_").trim_suffix("_").left(32)
	var stamp := "%04d%02d%02d_%02d%02d%02d" % [int(dt.get("year", 0)), int(dt.get("month", 0)), int(dt.get("day", 0)),
		int(dt.get("hour", 0)), int(dt.get("minute", 0)), int(dt.get("second", 0))]
	return "IdolDanceBattle_%s_%s" % [clean, stamp] if not clean.is_empty() else "IdolDanceBattle_%s" % stamp


## state: "recording", "saved" (detail = where), "cancelled", "error" (detail = why).
func _on_status(state: String, detail: String) -> void:
	recording = state == "recording"
	match state:
		"saved":
			last_saved = detail
		"error":
			last_error = detail
	state_changed.emit(state, detail)
	if recording and not _wanted:
		stop()  # The player left before Android started it: don't record the next song.
