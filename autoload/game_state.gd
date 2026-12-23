extends Node
## Settings, song library and the current session (mode, players, results, challenge).

enum Mode { SOLO, VS_CPU, LOCAL_BATTLE, CHALLENGE }

const MODE_NAMES: Array[String] = ["Solo Dance", "VS CPU Idol", "Local Battle", "Challenge"]
const SCENE_MENU := "res://scenes/main_menu.tscn"
const SCENE_SONG_SELECT := "res://scenes/song_select.tscn"
const SCENE_BATTLE_SETUP := "res://scenes/battle_setup.tscn"
const SCENE_SETTINGS := "res://scenes/settings.tscn"
const SCENE_STAGE := "res://scenes/dance_stage.tscn"
const SCENE_RESULTS := "res://scenes/results.tscn"
const SCENE_DANCE_MAKER := "res://scenes/dance_maker.tscn"

const SETTINGS_PATH := "user://settings.cfg"
const SONGS_PATH := "user://songs.json"
const BUILTIN_SONGS_PATH := "res://data/songs.json"
const SONG_DIR := "user://songs"
const REPLAY_DIR := "user://replays"
const CHART_DIR := "user://charts"
const MAX_REPLAYS := 20
const AUDIO_EXTENSIONS: Array[String] = ["mp3", "ogg", "wav"]
const SMOKE_TIMEOUT_SEC := 150.0

var settings := {
	"language": "",          ## Code from data/translations.json; "" = the phone's language.
	"player_name": "Player 1",
	"pose_source": 0,
	"camera_view": 1,
	"front_camera": true,
	"audio_offset_ms": 0,
	"difficulty": 1,
	"cpu_skill": 0.6,
	"show_debug": false,
	"card_scale": 1.0,       ## Pose-card size (0.7 - 1.5).
	"card_speed": 1.0,       ## Pose-card speed (0.5 - 2.0); higher = cards arrive faster, less look-ahead.
	"record_video": false,   ## Android 10+: record the screen while dancing.
	"gold_dances": 0,        ## Dances left with gold pose cards (the reward for watching an ad).
}
var songs: Array[Dictionary] = []

var mode := Mode.SOLO
var song: Dictionary = {}
var difficulty := 1
var chart_seed := 0
var players: Array[Dictionary] = []
var current_player := 0
var challenge: Dictionary = {}
## Play the player's own Dance Maker chart for this song instead of the generated one.
var use_custom_chart := false
var last_results: Dictionary = {}
## Camera picture of the best move of the last song (Creator mode). Memory only, never saved.
var best_moment_image: Image

## Automated testing (see tools/validate_project.py --smoke).
var smoke_test := false
var smoke_speed := 8.0
var capture_dir := ""
var _smoke_elapsed := 0.0
var _capture_timer := 0.0
var _capture_index := 0


func _ready() -> void:
	_parse_cmdline()
	load_settings()
	if smoke_test:
		settings["pose_source"] = 3  # Demo dancer; not saved.
		settings["audio_offset_ms"] = 0
		print("[smoke] started at speed x%.1f" % smoke_speed)
	I18n.apply("en" if smoke_test else str(settings["language"]))
	load_songs()
	start_session(Mode.SOLO)


func _process(delta: float) -> void:
	if smoke_test:
		_smoke_elapsed += delta
		if _smoke_elapsed > SMOKE_TIMEOUT_SEC:
			printerr("[smoke] TIMEOUT after %.0fs" % _smoke_elapsed)
			get_tree().quit(1)
	if not capture_dir.is_empty():
		_capture_timer += delta
		if _capture_timer >= 1.0:
			_capture_timer = 0.0
			_capture()


func _parse_cmdline() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--smoke-test":
			smoke_test = true
		elif arg.begins_with("--smoke-speed="):
			smoke_speed = maxf(1.0, float(arg.get_slice("=", 1)))
		elif arg.begins_with("--capture-dir="):
			capture_dir = arg.get_slice("=", 1)


func _capture() -> void:
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return
	var scene := get_tree().current_scene
	var scene_name := scene.name.to_snake_case() if scene != null else "none"
	DirAccess.make_dir_recursive_absolute(capture_dir)
	img.save_png("%s/%03d_%s.png" % [capture_dir, _capture_index, scene_name])
	_capture_index += 1


func go(scene_path: String) -> void:
	if smoke_test:
		print("[smoke] -> %s" % scene_path.get_file())
	get_tree().change_scene_to_file(scene_path)


# --- Settings -------------------------------------------------------------

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for key: String in settings.keys():
		settings[key] = cfg.get_value("settings", key, settings[key])
	if not cfg.has_section_key("settings", "camera_view"):
		migrate_settings(settings, cfg.get_value("settings", "show_camera", null))


## Settings saved by older versions: the camera image on/off switch became "camera_view".
static func migrate_settings(values: Dictionary, old_show_camera: Variant) -> void:
	if old_show_camera != null and not bool(old_show_camera):
		values["camera_view"] = 0


func save_settings() -> void:
	if smoke_test:
		return
	var cfg := ConfigFile.new()
	for key: String in settings.keys():
		cfg.set_value("settings", key, settings[key])
	cfg.save(SETTINGS_PATH)


# --- Gold pose cards (looks only: they don't change the score) ------------

func gold_dances() -> int:
	return maxi(int(settings["gold_dances"]), 0)


func add_gold_dances(count: int) -> void:
	settings["gold_dances"] = gold_dances() + count
	save_settings()


## Call when a dance is finished: one that was stopped early doesn't count.
func use_gold_dance() -> void:
	if gold_dances() > 0:
		add_gold_dances(-1)


# --- Songs ----------------------------------------------------------------

func load_songs() -> void:
	songs.clear()
	var builtin: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILTIN_SONGS_PATH))
	if typeof(builtin) == TYPE_ARRAY:
		for s: Variant in builtin:
			if typeof(s) == TYPE_DICTIONARY:
				var entry: Dictionary = s
				if not ResourceLoader.exists(str(entry.get("path", ""))):
					continue  # A song that was not downloaded into the project (see SongDownloader).
				entry["builtin"] = true
				entry["fingerprint"] = Fingerprint.of_string(str(entry.get("id", "")))
				songs.append(entry)
	if FileAccess.file_exists(SONGS_PATH):
		var imported: Variant = JSON.parse_string(FileAccess.get_file_as_string(SONGS_PATH))
		if typeof(imported) == TYPE_ARRAY:
			for s: Variant in imported:
				if typeof(s) == TYPE_DICTIONARY and FileAccess.file_exists(str(s.get("path", ""))):
					var entry: Dictionary = s
					entry["builtin"] = false
					songs.append(entry)


func save_songs() -> void:
	var imported: Array = []
	for s in songs:
		if not s.get("builtin", false):
			imported.append(s)
	var f := FileAccess.open(SONGS_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(imported, "  "))


func find_song(song_id: String) -> Dictionary:
	for s in songs:
		if s.get("id", "") == song_id:
			return s
	return {}


## Copies a music file the player picked into the game's storage. Returns the song entry,
## or {"error": "..."}.
func import_song(source_path: String, title := "") -> Dictionary:
	var bytes := FileAccess.get_file_as_bytes(source_path)
	if bytes.is_empty():
		return {"error": tr("Couldn't read that file (error %d).") % FileAccess.get_open_error()}
	# Look at the content, not the name: Android's file picker often returns an address without
	# ".mp3" (content://media/.../audio%3A1234).
	var ext := audio_type(bytes)
	if ext.is_empty():
		return {"error": "That isn't an MP3, OGG or WAV file."}
	if title.is_empty():
		title = song_title(source_path, PoseService.video.display_name(source_path))
	var fp := Fingerprint.of_bytes(bytes)
	DirAccess.make_dir_recursive_absolute(SONG_DIR)
	var dest := "%s/%08x.%s" % [SONG_DIR, fp, ext]
	var f := FileAccess.open(dest, FileAccess.WRITE)
	if f == null:
		return {"error": tr("Couldn't save the song (error %d).") % FileAccess.get_open_error()}
	f.store_buffer(bytes)
	f.close()
	var entry := {
		"id": "file_%08x" % fp,
		"title": title,
		"artist": "",
		"path": dest,
		"bpm": 0.0,
		"offset": 0.0,
		"start_beat": 0,
		"duration": 0.0,
		"fingerprint": fp,
		"builtin": false,
	}
	var stream := load_stream(entry)
	if stream == null:
		DirAccess.remove_absolute(dest)
		return {"error": "That file isn't a playable MP3/OGG/WAV."}
	entry["duration"] = stream.get_length()
	var existing := find_song(entry["id"])
	if not existing.is_empty():
		songs.erase(existing)
	songs.append(entry)
	save_songs()
	return entry


## "mp3", "ogg", "wav" or "" from the first bytes of a music file.
static func audio_type(bytes: PackedByteArray) -> String:
	if bytes.size() < 16:
		return ""
	if bytes.slice(0, 4) == "OggS".to_ascii_buffer():
		return "ogg"
	if bytes.slice(0, 4) == "RIFF".to_ascii_buffer() and bytes.slice(8, 12) == "WAVE".to_ascii_buffer():
		return "wav"
	if bytes.slice(0, 3) == "ID3".to_ascii_buffer():
		return "mp3"
	# An MPEG audio frame: 11 sync bits, then layer III (AAC streams use layer 0).
	if bytes[0] == 0xFF and bytes[1] & 0xE0 == 0xE0 and bytes[1] & 0x06 == 0x02:
		return "mp3"
	return ""


## Readable title from the file name Android reports, or from the path itself.
static func song_title(path: String, display_name := "") -> String:
	var file := display_name
	if file.is_empty():
		file = path.uri_decode() if path.begins_with("content://") else path
		file = file.get_file().get_slice(":", file.get_file().get_slice_count(":") - 1)
	var title := file.get_basename().replace("_", " ").strip_edges()
	return title if not title.is_empty() and not title.is_valid_int() else I18n.t("My song")


## Tempo of a 16-bit WAV file without playing it: {"bpm", "offset", "confidence"}, or {}.
static func detect_wav_tempo(path: String, max_seconds := 24.0) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 48:
		return {}
	var head := f.get_buffer(12)
	if head.slice(0, 4) != "RIFF".to_ascii_buffer():
		return {}
	var rate := 0
	var channels := 0
	while f.get_position() + 8 <= f.get_length():
		var chunk := f.get_buffer(4).get_string_from_ascii()
		var size := f.get_32()
		var body := f.get_position()
		if chunk == "fmt ":
			var format := f.get_16()
			channels = f.get_16()
			rate = f.get_32()
			f.seek(body + 14)
			if format != 1 or f.get_16() != 16 or channels < 1 or channels > 2 or rate < 8000:
				return {}
		elif chunk == "data" and rate > 0:
			# Skip a quiet intro, but stay inside short songs.
			var frame_bytes := channels * 2
			var total := size / frame_bytes / float(rate)
			var start := clampf(total - max_seconds, 0.0, 12.0)
			f.seek(body + int(start * rate) * frame_bytes)
			var pcm := f.get_buffer(int(minf(max_seconds, total) * rate) * frame_bytes)
			var samples := PackedFloat32Array()
			samples.resize(pcm.size() / frame_bytes)
			for i in samples.size():
				samples[i] = pcm.decode_s16(i * frame_bytes) / 32768.0
			var detector := BeatDetector.new(rate)
			detector.push_mono(samples)
			var est := detector.estimate()
			if float(est["bpm"]) <= 0.0:
				return {}
			est["offset"] = fposmod(start + float(est["offset"]), 60.0 / float(est["bpm"]))
			return est
		f.seek(body + size + (size & 1))
	return {}


## Removes an imported song: the game's copy of the music, its dance and its list entry. The file
## the player imported it from isn't touched. Built-in songs stay. False if nothing was deleted.
func delete_song(song_id: String) -> bool:
	var entry := find_song(song_id)
	var path := str(entry.get("path", ""))
	if entry.is_empty() or entry.get("builtin", false) or not path.begins_with(SONG_DIR + "/"):
		return false
	songs.erase(entry)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	delete_custom_chart(song_id)
	if str(song.get("id", "")) == song_id:
		song = {}
	save_songs()
	return true


## May recordings contain this song's music? Only built-in songs whose entry in data/songs.json says
## "record_sound": true (their "license" allows it). Imported songs never: the game can't know who
## owns them.
static func can_record_sound(entry: Dictionary) -> bool:
	return bool(entry.get("builtin", false)) and bool(entry.get("record_sound", false))


func load_stream(entry: Dictionary) -> AudioStream:
	var path: String = entry.get("path", "")
	if path.is_empty():
		return null
	if path.begins_with("res://"):
		return load(path) as AudioStream
	if not FileAccess.file_exists(path):
		return null
	match path.get_extension().to_lower():
		"mp3":
			return AudioStreamMP3.load_from_file(path)
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null


## Saves the detected tempo so every later play (and every battle opponent) gets the same chart.
func store_detected_tempo(bpm: float, offset: float, start_beat: int) -> void:
	song["bpm"] = snappedf(bpm, 0.01)
	song["offset"] = snappedf(offset, 0.001)
	song["start_beat"] = start_beat
	var stored := find_song(str(song.get("id", "")))
	if not stored.is_empty() and mode != Mode.CHALLENGE:
		stored["bpm"] = song["bpm"]
		stored["offset"] = song["offset"]
		stored["start_beat"] = start_beat
		save_songs()


# --- Session --------------------------------------------------------------

func start_session(new_mode: Mode) -> void:
	mode = new_mode
	challenge = {}
	use_custom_chart = false
	current_player = 0
	last_results = {}
	best_moment_image = null
	players = [{"name": I18n.numbered(str(settings["player_name"])), "results": {}}]
	difficulty = int(settings["difficulty"])


func setup_players(names: Array[String]) -> void:
	players.clear()
	for i in names.size():
		var player_name := names[i].strip_edges()
		if player_name.is_empty():
			player_name = tr("Player %d") % (i + 1)
		players.append({"name": player_name, "results": {}})
	current_player = 0


func mode_title() -> String:
	return MODE_NAMES[mode]


func current_player_name() -> String:
	if players.is_empty():
		return str(settings["player_name"])
	return str(players[current_player]["name"])


func has_next_player() -> bool:
	return mode == Mode.LOCAL_BATTLE and current_player + 1 < players.size()


func next_player() -> void:
	current_player = mini(current_player + 1, players.size() - 1)


func restart_battle() -> void:
	for p in players:
		p["results"] = {}
	current_player = 0


func record_result(results: Dictionary) -> void:
	last_results = results
	if not players.is_empty():
		players[current_player]["results"] = results


## Players that have danced, best score first.
func standings() -> Array[Dictionary]:
	var done: Array[Dictionary] = []
	for p in players:
		if not (p["results"] as Dictionary).is_empty():
			done.append(p)
	done.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["results"]["score"]) > int(b["results"]["score"]))
	return done


func tempo_known() -> bool:
	return float(song.get("bpm", 0.0)) > 0.0


## The chart for the current song, or null while the tempo is still unknown.
func build_chart(library: PoseLibrary, duration: float) -> Choreography:
	if use_custom_chart and mode != Mode.CHALLENGE:
		var own := load_custom_chart(str(song.get("id", "")))
		if own != null:
			own.duration = ceilf(duration)
			register_custom_poses(library, own)
			return own
	if not tempo_known():
		return null
	song["duration"] = duration
	if mode == Mode.CHALLENGE and not challenge.is_empty():
		chart_seed = int(challenge["seed"])
	else:
		chart_seed = ChoreographyGenerator.default_seed(str(song.get("id", "")), difficulty)
	# ceil() so the chart matches the duration stored in challenge codes exactly.
	return ChoreographyGenerator.generate(library, float(song["bpm"]), float(song.get("offset", 0.0)),
		ceilf(duration), difficulty, chart_seed, int(song.get("start_beat", 8)),
		str(song.get("id", "")), str(song.get("title", "")))


func make_challenge_code(score: int) -> String:
	if not tempo_known() or use_custom_chart:
		return ""  # Codes rebuild generated charts from a seed; Dance Maker charts can't be sent that way.
	return ChallengeCode.encode({
		"difficulty": difficulty,
		"fingerprint": int(song.get("fingerprint", 0)),
		"bpm": float(song["bpm"]),
		"offset": float(song.get("offset", 0.0)),
		"duration": float(song.get("duration", 0.0)),
		"seed": chart_seed,
		"start_beat": int(song.get("start_beat", 8)),
		"score": score,
	})


## Sets up a CHALLENGE session from a code. Returns {ok, error}.
func accept_challenge(code: String) -> Dictionary:
	var d := ChallengeCode.decode(code)
	if not d["ok"]:
		return d
	for s in songs:
		if int(s.get("fingerprint", -1)) == int(d["fingerprint"]):
			start_session(Mode.CHALLENGE)
			challenge = d
			song = s.duplicate()
			song["bpm"] = d["bpm"]
			song["offset"] = d["offset"]
			song["start_beat"] = d["start_beat"]
			difficulty = int(d["difficulty"])
			return {"ok": true, "error": "", "title": str(s.get("title", ""))}
	return {"ok": false, "error": "You need the same song file. Import it first, then paste the code again."}


# --- Replays --------------------------------------------------------------

## Saves the run's pose stream (body joints only) for highlight clips and esports review.
func save_replay(chart: Choreography, frames: PackedFloat32Array, results: Dictionary) -> String:
	if smoke_test:
		return ""
	DirAccess.make_dir_recursive_absolute(REPLAY_DIR)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	var path := "%s/%s_%s.replay" % [REPLAY_DIR, stamp, current_player_name().validate_filename()]
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return ""
	f.store_var({"version": 1, "player": current_player_name(), "mode": MODE_NAMES[mode],
		"chart": chart.to_dict(), "results": results, "frame_floats": Body.PACKET_SIZE})
	f.store_var(frames)
	f.close()
	var files := Array(DirAccess.get_files_at(REPLAY_DIR))
	files.sort()
	while files.size() > MAX_REPLAYS:
		DirAccess.remove_absolute("%s/%s" % [REPLAY_DIR, files.pop_front()])
	return path


# --- Dance Maker charts ----------------------------------------------------

static func chart_path(song_id: String) -> String:
	return "%s/%s.json" % [CHART_DIR, song_id.validate_filename()]


func has_custom_chart(song_id: String) -> bool:
	return not song_id.is_empty() and FileAccess.file_exists(chart_path(song_id))


func load_custom_chart(song_id: String) -> Choreography:
	if not has_custom_chart(song_id):
		return null
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(chart_path(song_id)))
	if typeof(data) != TYPE_DICTIONARY:
		return null
	var c := Choreography.from_dict(data)
	c.custom = true
	c.retime()
	c.track = _load_track(track_path(song_id))
	return c


static func track_path(song_id: String) -> String:
	return "%s/%s.bones" % [CHART_DIR, song_id.validate_filename()]


static func _load_track(path: String) -> BoneTrack:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return null
	var head: Variant = f.get_var()
	var packets: Variant = f.get_var()
	if typeof(head) != TYPE_DICTIONARY or typeof(packets) != TYPE_PACKED_FLOAT32_ARRAY \
			or packets.size() % Body.PACKET_SIZE != 0:
		return null
	var t := BoneTrack.new()
	t.title = str(head.get("title", ""))
	t.song_id = str(head.get("song_id", ""))
	t.bpm = float(head.get("bpm", 0.0))
	t.offset = float(head.get("offset", 0.0))
	t.source = str(head.get("source", ""))
	t.data = packets
	return t


static func _save_track(path: String, t: BoneTrack) -> bool:
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_var({"title": t.title, "song_id": t.song_id, "bpm": t.bpm, "offset": t.offset, "source": t.source})
	f.store_var(t.data)
	return true


func save_custom_chart(chart: Choreography) -> bool:
	DirAccess.make_dir_recursive_absolute(CHART_DIR)
	chart.custom = true
	var f := FileAccess.open(chart_path(chart.song_id), FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(chart.to_dict(), "  "))
	if chart.track != null:
		return _save_track(track_path(chart.song_id), chart.track)
	if FileAccess.file_exists(track_path(chart.song_id)):
		DirAccess.remove_absolute(track_path(chart.song_id))
	return true


func delete_custom_chart(song_id: String) -> void:
	if has_custom_chart(song_id):
		DirAccess.remove_absolute(chart_path(song_id))
		if FileAccess.file_exists(track_path(song_id)):
			DirAccess.remove_absolute(track_path(song_id))


## Makes the chart's captured poses known to the library (judge, demo dancer and lane all use it).
static func register_custom_poses(library: PoseLibrary, chart: Choreography) -> void:
	for p in chart.custom_poses:
		library.add_custom(p)
