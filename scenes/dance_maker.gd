extends Control
## Dance Maker: build your own choreography for any song. Put poses from the library (or your
## own) on beats, set the tempo (or tap it), and choose the card speed. Whole dances can come from
## the camera ("Record my dance"), a video ("From video", see VideoImporter.ENABLED) or a dance
## file ("Import dance"), and leave the phone again as a dance file.

const SNAPS: Array[float] = [1.0, 0.5, 2.0, 4.0]
const SNAP_NAMES: Array[String] = ["Every beat", "Half beats", "Every 2 beats", "Every 4 beats"]
const COUNTDOWN_SECONDS := 3.0
const EDITOR_CARD_SCALE := 0.75
const MARGINS := Vector4(24, 28, 24, 24)
const FRESH_POSE_MSEC := 500
const MIN_RECORDED_FRAMES := 30
const VIDEO_FILTER := "*.mp4, *.m4v, *.mov, *.webm, *.mkv ; "

enum Countdown { NONE, CAPTURE, RECORD }

@onready var song_option: OptionButton = %SongOption
@onready var bpm_stepper: Stepper = %BpmStepper
@onready var offset_stepper: Stepper = %OffsetStepper
@onready var speed_label: Label = %SpeedLabel
@onready var speed_slider: HSlider = %SpeedSlider
@onready var pose_view: SkeletonView = %PoseView
@onready var pose_caption: Label = %PoseCaption
@onready var pose_grid: GridContainer = %PoseGrid
@onready var lane: MoveLane = %Lane
@onready var play_button: Button = %PlayButton
@onready var snap_option: OptionButton = %SnapOption
@onready var time_label: Label = %TimeLabel
@onready var seek_slider: HSlider = %SeekSlider
@onready var capture_button: Button = %CaptureButton
@onready var record_button: Button = %RecordButton
@onready var video_button: Button = %VideoButton
@onready var auto_button: Button = %AutoButton
@onready var status_label: Label = %StatusLabel
@onready var busy: Control = %Busy
@onready var busy_label: Label = %BusyLabel
@onready var busy_bar: ProgressBar = %BusyBar
@onready var file_dialog: FileDialog = %FileDialog

var library := PoseLibrary.load_default()
var chart: Choreography
var song: Dictionary = {}
var player: AudioStreamPlayer
var length := 0.0
var cursor := 0.0          ## Song time (seconds) of the edit point.
var snap := 1.0
var _taps: Array[float] = []
var _countdown := Countdown.NONE
var _countdown_left := 0.0
var _recording: BoneTrack
var _last_pose_time := -1.0
var _auto_filled := false  ## The cards come straight from the bones, so they follow tempo changes.
var _dirty := false
var _video_title := ""


func _ready() -> void:
	player = AudioStreamPlayer.new()
	add_child(player)
	_fit_screen()
	get_viewport().size_changed.connect(_fit_screen)
	video_button.visible = VideoImporter.ENABLED
	PoseService.video.progress.connect(_on_video_progress)
	PoseService.video.finished.connect(_on_video_finished)
	PoseService.video.failed.connect(_on_video_failed)
	snap_option.clear()
	for n in SNAP_NAMES:
		snap_option.add_item(n)
	if GameState.songs.is_empty():
		status_label.text = "No songs yet. Import one in Solo Dance > Import first."
		return
	_fill_song_list(str(GameState.song.get("id", "")))


func _exit_tree() -> void:
	PoseService.video.cancel()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_on_back_pressed()


## Taller phones get bigger buttons; the notch and rounded corners stay free.
func _fit_screen() -> void:
	SafeArea.apply($Margin, MARGINS)
	var row := button_height(get_viewport_rect().size.y)
	for node in get_tree().get_nodes_in_group("touch"):
		var c := node as Control
		if c != null and is_ancestor_of(c):
			c.custom_minimum_size.y = row + (26.0 if c is Stepper else 0.0)


static func button_height(screen_height: float) -> float:
	return clampf(64.0 + (screen_height - 1280.0) * 0.075, 60.0, 88.0)


func _fill_song_list(selected_id: String) -> void:
	song_option.clear()
	for s in GameState.songs:
		song_option.add_item(str(s.get("title", "?")))
	var index := maxi(GameState.songs.find(GameState.find_song(selected_id)), 0)
	song_option.select(index)
	_load_song(index)


func _load_song(index: int) -> void:
	_stop()
	song = GameState.songs[index]
	var stream := GameState.load_stream(song)
	player.stream = stream
	length = stream.get_length() if stream != null else float(song.get("duration", 0.0))
	chart = GameState.load_custom_chart(str(song.get("id", "")))
	if chart == null:
		chart = Choreography.new()
		chart.song_id = str(song.get("id", ""))
		chart.title = str(song.get("title", ""))
		chart.bpm = float(song["bpm"]) if _tempo_known() else 120.0
		chart.offset = float(song.get("offset", 0.0))
		chart.start_beat = 0
		chart.custom = true
	chart.duration = length
	seek_slider.max_value = maxf(length, 1.0)
	_auto_filled = false
	_taps.clear()
	_show_chart()
	cursor = maxf(chart.offset, 0.0)
	_dirty = false
	status_label.text = "Tap a pose to put it on the current beat. While the song plays, poses land on the beat you hear."


func _tempo_known() -> bool:
	return float(song.get("bpm", 0.0)) > 0.0


## Shows the current chart in every control (after loading, importing or recording).
func _show_chart() -> void:
	GameState.register_custom_poses(library, chart)
	bpm_stepper.set_value_no_signal(chart.bpm)
	offset_stepper.set_value_no_signal(chart.offset)
	var speed := chart.card_speed if chart.card_speed > 0.0 else float(GameState.settings["card_speed"])
	speed_slider.set_value_no_signal(speed * 100.0)
	lane.chart = chart
	lane.library = library
	lane.apply_style(EDITOR_CARD_SCALE, speed)
	_update_speed_label()
	_fill_poses()


## Your own poses first, then the library.
func _fill_poses() -> void:
	for c in pose_grid.get_children():
		c.queue_free()
	for p in chart.custom_poses:
		_add_pose(p)
	for id in library.order:
		var pose := library.get_pose(id)
		if int(pose["tier"]) >= 1 or id == "ready":
			_add_pose(pose)
	auto_button.disabled = chart.track == null


func _add_pose(pose: Dictionary) -> void:
	var b := PoseButton.new(pose)
	b.pressed.connect(_place.bind(str(pose["id"])))
	pose_grid.add_child(b)


func _process(delta: float) -> void:
	if chart == null:
		return
	if player.playing:
		cursor = player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()
	elif _recording != null:
		_finish_recording()  # The song ended.
	elif play_button.text != "Play":
		play_button.text = "Play"
	if _countdown != Countdown.NONE:
		_run_countdown(delta)
	if _recording != null:
		_record_pose()
	_update_pose_view()
	lane.song_time = cursor
	lane.queue_redraw()
	seek_slider.set_value_no_signal(cursor)
	var beat := current_beat()
	var here := chart.move_at_beat(beat)
	var here_id := str(chart.moves[here]["pose"]) if here >= 0 else ""
	for c in pose_grid.get_children():
		if c is PoseButton:
			c.selected = str(c.pose.get("id", "")) == here_id
	time_label.text = tr("%d:%04.1f  beat %s") % [int(maxf(cursor, 0.0) / 60.0), fmod(maxf(cursor, 0.0), 60.0), String.num(beat, 1)]


func _camera_frame() -> PoseFrame:
	var frame := PoseService.get_frame()
	return frame if frame != null and PoseService.pose_age_msec() < FRESH_POSE_MSEC else null


## The camera while capturing or recording; otherwise the recorded dance, or the last pose card.
func _update_pose_view() -> void:
	if _countdown != Countdown.NONE or _recording != null:
		var live := _camera_frame()
		pose_view.set_frame(live)
		pose_caption.text = "You" if live != null else "Step into the camera view"
		return
	if chart.track != null:
		var f := chart.track.frame_for_song(chart, cursor)
		if f != null:
			pose_view.set_frame(f)
			pose_caption.text = "Recorded dance"
			return
	var i := chart.next_move_index(cursor + chart.beat_length() * 0.5) - 1
	var pose := library.get_pose(str(chart.moves[i]["pose"])) if i >= 0 else {}
	var angles: PackedFloat32Array = pose["angles"] if not pose.is_empty() else Body.standing_angles()
	pose_view.set_frame(PoseFrame.from_angles(angles, Vector2(0.5, 0.6), 0.15, 0.0))
	pose_caption.text = I18n.numbered(str(pose.get("name", "")))


func current_beat() -> float:
	return snappedf(chart.beat_at(cursor), snap)


func _go_to_beat(beat: float) -> void:
	_stop()
	cursor = clampf(chart.time_of_beat(beat), 0.0, maxf(length, 0.0))


func _stop() -> void:
	if _recording != null:
		_finish_recording()
	player.stop()
	play_button.text = "Play"


func _play_from(time: float) -> void:
	player.play(clampf(time, 0.0, length))
	play_button.text = "Pause"


func _changed() -> void:
	_dirty = true


# --- Buttons and controls ----------------------------------------------------

func _on_song_option_item_selected(index: int) -> void:
	_autosave()
	_load_song(index)


func _place(pose_id: String) -> void:
	var beat := current_beat()
	if beat < 0.0:
		status_label.text = "That's before the first beat. Move forward or change \"First beat at\"."
		return
	chart.set_move(beat, pose_id)
	_auto_filled = false
	_changed()
	status_label.text = tr("%s on beat %s") % [I18n.numbered(str(library.get_pose(pose_id).get("name", pose_id))), String.num(beat, 1)]


func _on_play_button_pressed() -> void:
	if player.playing:
		_stop()
		cursor = snappedf(cursor, 0.001)
		return
	if player.stream == null:
		status_label.text = "Couldn't load this song's audio."
		return
	_play_from(cursor)


func _on_prev_button_pressed() -> void:
	_go_to_beat(current_beat() - snap)


func _on_next_button_pressed() -> void:
	_go_to_beat(current_beat() + snap)


func _on_seek_slider_value_changed(value: float) -> void:
	if _recording != null:
		return
	cursor = value
	if player.playing:
		player.seek(value)


func _on_snap_option_item_selected(index: int) -> void:
	snap = SNAPS[index]


func _on_bpm_stepper_value_changed(value: float) -> void:
	chart.bpm = value
	_tempo_changed()


func _on_offset_stepper_value_changed(value: float) -> void:
	chart.offset = value
	_tempo_changed()


func _tempo_changed() -> void:
	chart.retime()
	if _auto_filled:
		_fill_from_bones(snap)  # Take the poses at the new beats.
	_changed()


func _on_tap_button_down() -> void:
	if not player.playing:
		status_label.text = "Press Play, then tap along with the beat."
		return
	if not _taps.is_empty() and (cursor - _taps[-1] > 2.5 or cursor <= _taps[-1]):
		_taps.clear()  # A long pause or a jump starts a new tap run.
	_taps.append(cursor)
	if _taps.size() > 16:
		_taps.remove_at(0)
	var tempo := Choreography.tempo_from_taps(_taps)
	if tempo.is_empty():
		status_label.text = tr("Keep tapping on the beat... (%d)") % _taps.size()
		return
	chart.bpm = float(tempo["bpm"])
	chart.offset = float(tempo["offset"])
	bpm_stepper.set_value_no_signal(chart.bpm)
	offset_stepper.set_value_no_signal(chart.offset)
	_tempo_changed()
	status_label.text = tr("Tempo: %s BPM from %d taps") % [str(tempo["bpm"]), _taps.size()]


func _on_speed_slider_value_changed(value: float) -> void:
	chart.card_speed = value / 100.0
	lane.apply_style(EDITOR_CARD_SCALE, chart.card_speed)
	_update_speed_label()
	_changed()


func _update_speed_label() -> void:
	speed_label.text = tr("Card speed %.1fx") % (speed_slider.value / 100.0)


func _on_delete_button_pressed() -> void:
	var beat := current_beat()
	if chart.remove_move(beat):
		_auto_filled = false
		_changed()
		status_label.text = tr("Removed the pose on beat %s") % String.num(beat, 1)
	else:
		status_label.text = tr("There's no pose on beat %s.") % String.num(beat, 1)


func _on_clear_button_pressed() -> void:
	chart.moves.clear()
	_auto_filled = false
	_changed()
	status_label.text = "All pose cards removed."


## Swaps left and right everywhere (for videos that were already mirrored).
func _on_flip_button_pressed() -> void:
	if chart.track != null:
		chart.track.mirror()
	for p in chart.custom_poses:
		p["angles"] = Body.mirror_angles(p["angles"])
		p["mask"] = Body.mirror_mask(p["mask"])
		library.add_custom(p)
	for m in chart.moves:
		var other := str(library.get_pose(str(m["pose"])).get("mirror_of", ""))
		if not other.is_empty():
			m["pose"] = other
	_fill_poses()
	_changed()
	status_label.text = "Left and right swapped."


func _on_save_button_pressed() -> void:
	_save()


func _save() -> bool:
	# Drop captured poses that aren't used any more.
	var used := {}
	for m in chart.moves:
		used[str(m["pose"])] = true
	chart.custom_poses = chart.custom_poses.filter(func(p: Dictionary) -> bool: return used.has(str(p["id"])))
	chart.duration = length
	var ok := GameState.save_custom_chart(chart)
	status_label.text = "Saved! Pick this song in Solo Dance and turn on \"Dance my Dance Maker chart\"." if ok else "Couldn't save the chart."
	_dirty = not ok
	return ok


func _autosave() -> void:
	if _dirty and chart != null and (not chart.moves.is_empty() or chart.track != null):
		_save()


func _on_dance_button_pressed() -> void:
	if chart == null or chart.moves.is_empty():
		status_label.text = "Add some poses first."
		return
	if not _save():
		return
	_stop()
	GameState.start_session(GameState.Mode.SOLO)
	GameState.song = song.duplicate()
	GameState.use_custom_chart = true
	GameState.go(GameState.SCENE_STAGE)


func _on_back_pressed() -> void:
	if busy.visible:
		_on_busy_cancel_pressed()
		return
	_stop()
	_autosave()
	GameState.go(GameState.SCENE_MENU)


# --- Your own poses and dances (camera) ----------------------------------------

func _on_capture_button_pressed() -> void:
	_start_countdown(Countdown.CAPTURE, "Step back and strike your pose!")


func _on_record_button_pressed() -> void:
	if _recording != null:
		_stop()
		return
	if player.stream == null:
		status_label.text = "Couldn't load this song's audio."
		return
	_start_countdown(Countdown.RECORD, "Step back until your whole body is in view. The song starts from the top.")


func _start_countdown(kind: Countdown, text: String) -> void:
	if _countdown != Countdown.NONE:
		_countdown = Countdown.NONE  # Pressed again: cancel.
		_update_make_buttons()
		return
	_stop()
	_countdown = kind
	_countdown_left = COUNTDOWN_SECONDS
	status_label.text = text


func _run_countdown(delta: float) -> void:
	_countdown_left -= delta
	var text := tr("Get ready... %d") % ceili(maxf(_countdown_left, 0.0))
	if _countdown == Countdown.CAPTURE:
		capture_button.text = text
	else:
		record_button.text = text
	if _countdown_left > 0.0:
		return
	var kind := _countdown
	_countdown = Countdown.NONE
	if kind == Countdown.CAPTURE:
		_capture()
	else:
		_recording = BoneTrack.new()
		_recording.source = "camera"
		_play_from(0.0)
	_update_make_buttons()


func _update_make_buttons() -> void:
	capture_button.text = "Capture one pose"
	record_button.text = "Stop recording" if _recording != null else "Record my dance"
	capture_button.disabled = _recording != null


func _capture() -> void:
	var frame := _camera_frame()
	if frame == null:
		status_label.text = "No body seen. Check the camera (Settings > Body tracking)."
		return
	var n := chart.custom_poses.size() + 1
	var id := "my_%08x_%d" % [hash(chart.song_id) & 0xffffffff, Time.get_ticks_msec()]
	var pose := Choreography.make_custom_pose(frame.bone_angles(), id, "My move %d" % n)
	if pose.is_empty():
		status_label.text = "Couldn't see enough of your body. Show your whole body and try again."
		return
	chart.custom_poses.append(pose)
	library.add_custom(pose)
	_fill_poses()
	_place(id)


func _record_pose() -> void:
	var frame := _camera_frame()
	if frame == null or frame.timestamp == _last_pose_time:
		return
	# The picture was taken a moment before the pose arrived.
	var time := cursor - maxf(PoseService.processing_ms(), 0.0) / 1000.0
	if _recording.frame_count() > 0 and time - _recording.end_time() < 1.0 / BoneTrack.FPS - 0.01:
		return
	_last_pose_time = frame.timestamp
	_recording.append(frame, time)


func _finish_recording() -> void:
	var track := _recording
	_recording = null
	player.stop()
	_update_make_buttons()
	if track.frame_count() < MIN_RECORDED_FRAMES:
		status_label.text = "Too short, or your body wasn't seen. Nothing was changed."
		return
	track.clean()
	_use_track(track, tr("Recorded %d s") % roundi(track.end_time() - track.start_time()))


# --- Whole dances: bones, files and videos --------------------------------------

## Makes a recorded dance the current chart of the current song (1:1 with the music).
func _use_track(track: BoneTrack, what: String) -> void:
	track.song_id = chart.song_id
	track.title = chart.title
	track.bpm = chart.bpm
	track.offset = chart.offset
	chart.track = track
	_fill_from_bones(BoneTrack.comfortable_step(chart.bpm))
	cursor = clampf(float(chart.moves[0]["time"]) if not chart.moves.is_empty() else 0.0, 0.0, length)
	_changed()
	status_label.text = tr("%s: %d pose cards. Press Play to check them, or change the tempo.") % [what, chart.moves.size()]


func _fill_from_bones(step: float) -> void:
	chart.track.fill_chart(chart, step)
	_auto_filled = true
	snap = step
	snap_option.select(maxi(SNAPS.find(step), 0))
	GameState.register_custom_poses(library, chart)
	_fill_poses()


func _on_auto_button_pressed() -> void:
	if chart.track == null:
		return
	_fill_from_bones(snap)
	_changed()
	status_label.text = tr("%d pose cards from the recorded dance (%s).") % [chart.moves.size(), tr(SNAP_NAMES[snap_option.selected])]


func _on_import_button_pressed() -> void:
	_stop()
	# No filter on Android: file managers disagree about the type of .json files.
	var filters := PackedStringArray() if OS.has_feature("mobile") else PackedStringArray(["*.json ; " + tr("Dance files")])
	_pick_file(tr("Import a dance"), FileDialog.FILE_MODE_OPEN_FILE, "", filters, _import_dance)


func _import_dance(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		status_label.text = "Couldn't open that file."
		return
	if f.get_length() > DanceFile.MAX_BYTES:
		status_label.text = "That file is too big."
		return
	var imported := DanceFile.import_text(f.get_buffer(f.get_length()).get_string_from_utf8(), library)
	if imported.has("error"):
		status_label.text = str(imported["error"])
		return
	DanceFile.apply(imported, chart, _tempo_known() or not chart.moves.is_empty())
	_auto_filled = imported["chart"] == null
	_show_chart()
	_changed()
	cursor = clampf(float(chart.moves[0]["time"]) if not chart.moves.is_empty() else 0.0, 0.0, length)
	status_label.text = (tr("Imported \"%s\" onto this song: %d pose cards and the recorded dance.") if chart.track != null \
		else tr("Imported \"%s\" onto this song: %d pose cards.")) % [imported["title"], chart.moves.size()]


func _on_export_button_pressed() -> void:
	if chart == null or (chart.moves.is_empty() and chart.track == null):
		status_label.text = "Nothing to export yet: add poses, record a dance or import one."
		return
	_stop()
	_pick_file(tr("Export this dance"), FileDialog.FILE_MODE_SAVE_FILE, DanceFile.file_name(chart.title),
		PackedStringArray(["*.json ; " + tr("Dance files")]), _export_dance)


func _export_dance(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		status_label.text = tr("Couldn't save there (error %d).") % FileAccess.get_open_error()
		return
	f.store_string(DanceFile.export_text(chart))
	var ok := f.get_error() == OK
	f.close()
	status_label.text = "Dance exported. The music isn't in the file: friends need the same song, or any other." if ok else "Couldn't write the file."


func _on_video_button_pressed() -> void:
	if not PoseService.video.is_supported():
		status_label.text = "Videos are read on the phone. On a PC, run tools/video_to_dance.py and import the two files it makes."
		return
	_stop()
	_pick_file(tr("Choose a dance video"), FileDialog.FILE_MODE_OPEN_FILE, "", PackedStringArray([VIDEO_FILTER + tr("Videos")]), _import_video)


func _import_video(path: String) -> void:
	_autosave()
	_video_title = GameState.song_title(path, PoseService.video.display_name(path))
	if PoseService.video.start(path):
		busy_bar.value = 0.0
		busy_label.text = tr("Reading \"%s\"...\nKeep the game open. This can take a few minutes.") % _video_title
		busy.visible = true


func _on_video_progress(fraction: float) -> void:
	busy_bar.value = fraction


func _on_busy_cancel_pressed() -> void:
	busy_label.text = "Cancelling..."
	PoseService.video.cancel()


func _on_video_failed(reason: String) -> void:
	busy.visible = false
	status_label.text = reason if not reason.is_empty() else "Video import cancelled."


## The video's music becomes a new song, and its dancer the dance on it. A silent video goes
## onto the song that's already open.
func _on_video_finished(result: Dictionary) -> void:
	busy.visible = false
	var track: BoneTrack = result["track"]
	var note := ""
	if str(result["music"]).is_empty():
		note = tr("The video has no sound, so its dance is on this song")
	else:
		var entry := GameState.import_song(str(result["music"]), _video_title)
		if entry.has("error"):
			VideoImporter.clean_up()
			status_label.text = str(entry["error"])
			return
		var tempo := GameState.detect_wav_tempo(str(entry["path"]))
		if float(tempo.get("confidence", 0.0)) >= BeatDetector.CONFIDENT:
			entry["bpm"] = snappedf(float(tempo["bpm"]), 0.01)
			entry["offset"] = snappedf(float(tempo["offset"]), 0.001)
			entry["start_beat"] = 8
			GameState.save_songs()
			note = tr("%d BPM") % roundi(entry["bpm"])
		else:
			note = tr("Tempo unsure: tap the beat")
		_fill_song_list(str(entry["id"]))
		if not tempo.is_empty():
			chart.bpm = snappedf(float(tempo["bpm"]), 0.01)
			chart.offset = snappedf(float(tempo["offset"]), 0.001)
		chart.moves.clear()
		chart.custom_poses.clear()
		_show_chart()
	VideoImporter.clean_up()
	_use_track(track, note)


## Android's and the desktop's own file window where there is one, otherwise Godot's.
func _pick_file(title: String, file_mode: FileDialog.FileMode, file_name: String, filters: PackedStringArray, then: Callable) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var native_mode := DisplayServer.FILE_DIALOG_MODE_SAVE_FILE if file_mode == FileDialog.FILE_MODE_SAVE_FILE \
			else DisplayServer.FILE_DIALOG_MODE_OPEN_FILE
		DisplayServer.file_dialog_show(title, "", file_name, false, native_mode, filters,
			func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
				if ok and not paths.is_empty():
					then.call(paths[0]))
		return
	for c in file_dialog.file_selected.get_connections():
		file_dialog.file_selected.disconnect(c["callable"])
	file_dialog.file_selected.connect(then, CONNECT_ONE_SHOT)
	file_dialog.title = title
	file_dialog.file_mode = file_mode
	file_dialog.filters = filters
	file_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	file_dialog.current_file = file_name
	file_dialog.popup_centered_ratio(0.9)
