extends Control
## Dance Maker: build your own choreography for any song. Put poses from the library (or your
## own, captured with the camera) on beats, set the tempo (or tap it), and choose the card speed.

const SNAPS: Array[float] = [1.0, 0.5, 2.0]
const SNAP_NAMES: Array[String] = ["Every beat", "Half beats", "Every 2 beats"]
const CAPTURE_SECONDS := 3.0
const EDITOR_CARD_SCALE := 0.8

@onready var song_option: OptionButton = %SongOption
@onready var bpm_spin: SpinBox = %BpmSpin
@onready var offset_spin: SpinBox = %OffsetSpin
@onready var speed_label: Label = %SpeedLabel
@onready var speed_slider: HSlider = %SpeedSlider
@onready var pose_view: SkeletonView = %PoseView
@onready var pose_list: ItemList = %PoseList
@onready var lane: MoveLane = %Lane
@onready var play_button: Button = %PlayButton
@onready var snap_option: OptionButton = %SnapOption
@onready var time_label: Label = %TimeLabel
@onready var seek_slider: HSlider = %SeekSlider
@onready var capture_button: Button = %CaptureButton
@onready var status_label: Label = %StatusLabel

var library := PoseLibrary.load_default()
var chart: Choreography
var song: Dictionary = {}
var player := AudioStreamPlayer.new()
var length := 0.0
var cursor := 0.0          ## Song time (seconds) of the edit point.
var snap := 1.0
var _taps: Array[float] = []
var _capture_left := -1.0
var _dirty := false


func _ready() -> void:
	add_child(player)
	snap_option.clear()
	for n in SNAP_NAMES:
		snap_option.add_item(n)
	song_option.clear()
	for s in GameState.songs:
		song_option.add_item(str(s.get("title", "?")))
	if GameState.songs.is_empty():
		status_label.text = "No songs yet. Import one in Solo Dance > Import first."
		return
	var start := maxi(GameState.songs.find(GameState.find_song(str(GameState.song.get("id", "")))), 0)
	song_option.select(start)
	_load_song(start)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_on_back_pressed()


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
		chart.bpm = float(song.get("bpm", 0.0)) if float(song.get("bpm", 0.0)) > 0.0 else 120.0
		chart.offset = float(song.get("offset", 0.0))
		chart.start_beat = 0
		chart.custom = true
	chart.duration = length
	GameState.register_custom_poses(library, chart)
	bpm_spin.set_value_no_signal(chart.bpm)
	offset_spin.set_value_no_signal(chart.offset)
	var speed := chart.card_speed if chart.card_speed > 0.0 else float(GameState.settings["card_speed"])
	speed_slider.set_value_no_signal(speed * 100.0)
	seek_slider.max_value = maxf(length, 1.0)
	lane.chart = chart
	lane.library = library
	lane.apply_style(EDITOR_CARD_SCALE, speed)
	_fill_pose_list()
	cursor = maxf(chart.offset, 0.0)
	_dirty = false
	_taps.clear()
	_update_speed_label()
	status_label.text = "Tap a pose to put it on the current beat. Play the song and tap poses to place them live."


func _fill_pose_list() -> void:
	pose_list.clear()
	for id in library.order:
		var pose := library.get_pose(id)
		if int(pose["tier"]) >= 1 or id == "ready":
			_add_pose_item(pose)
	for p in chart.custom_poses:
		_add_pose_item(p)


func _add_pose_item(pose: Dictionary) -> void:
	var i := pose_list.add_item(str(pose["name"]))
	pose_list.set_item_metadata(i, str(pose["id"]))


func _process(delta: float) -> void:
	if chart == null:
		return
	if player.playing:
		cursor = player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()
	elif play_button.text != "Play":
		play_button.text = "Play"
	if _capture_left >= 0.0:
		_capture_left -= delta
		capture_button.text = "Hold it... %d" % ceili(maxf(_capture_left, 0.0))
		if _capture_left < 0.0:
			_capture()
	_update_pose_view()
	lane.song_time = cursor
	lane.queue_redraw()
	seek_slider.set_value_no_signal(cursor)
	var beat := current_beat()
	var on_beat := chart.move_at_beat(beat)
	time_label.text = "%d:%04.1f  beat %s%s" % [int(cursor / 60.0), fmod(maxf(cursor, 0.0), 60.0), str(beat), "  ●" if on_beat >= 0 else ""]


## Live skeleton from the camera with the pose on the current beat as a ghost; without a camera,
## just that pose.
func _update_pose_view() -> void:
	var i := chart.move_at_beat(current_beat())
	var target := library.get_pose(str(chart.moves[i]["pose"])) if i >= 0 else {}
	var frame := PoseService.get_frame()
	if frame != null and PoseService.pose_age_msec() < 500:
		pose_view.set_frame(frame)
		pose_view.ghost_pose = target
	else:
		var angles: PackedFloat32Array = target["angles"] if not target.is_empty() else Body.standing_angles()
		pose_view.set_frame(PoseFrame.from_angles(angles, Vector2(0.5, 0.6), 0.15, 0.0))
		pose_view.ghost_pose = {}


func current_beat() -> float:
	return snappedf(chart.beat_at(cursor), snap)


func _go_to_beat(beat: float) -> void:
	_stop()
	cursor = clampf(chart.time_of_beat(beat), 0.0, maxf(length, 0.0))


func _stop() -> void:
	player.stop()
	play_button.text = "Play"


func _changed() -> void:
	_dirty = true


# --- Buttons and controls ----------------------------------------------------

func _on_song_option_item_selected(index: int) -> void:
	_autosave()
	_load_song(index)


func _on_pose_list_item_clicked(index: int, _at: Vector2, _button: int) -> void:
	_place(str(pose_list.get_item_metadata(index)))


func _place(pose_id: String) -> void:
	var beat := current_beat()
	if beat < 0.0:
		status_label.text = "That's before beat 0. Move forward or change the start time."
		return
	chart.set_move(beat, pose_id)
	_changed()
	status_label.text = "%s on beat %s" % [library.get_pose(pose_id).get("name", pose_id), str(beat)]


func _on_play_button_pressed() -> void:
	if player.playing:
		_stop()
		cursor = snappedf(cursor, 0.001)
		return
	if player.stream == null:
		status_label.text = "Couldn't load this song's audio."
		return
	player.play(clampf(cursor, 0.0, length))
	play_button.text = "Pause"


func _on_prev_button_pressed() -> void:
	_go_to_beat(current_beat() - snap)


func _on_next_button_pressed() -> void:
	_go_to_beat(current_beat() + snap)


func _on_seek_slider_value_changed(value: float) -> void:
	cursor = value
	if player.playing:
		player.seek(value)


func _on_snap_option_item_selected(index: int) -> void:
	snap = SNAPS[index]


func _on_bpm_spin_value_changed(value: float) -> void:
	chart.bpm = value
	chart.retime()
	_changed()


func _on_offset_spin_value_changed(value: float) -> void:
	chart.offset = value
	chart.retime()
	_changed()


func _on_tap_button_pressed() -> void:
	if not player.playing:
		status_label.text = "Press Play, then tap along with the beat."
		return
	_taps.append(cursor)
	if _taps.size() > 16:
		_taps.remove_at(0)
	if _taps.size() > 1 and _taps[-1] - _taps[-2] > 2.5:
		_taps = [cursor]  # A long pause starts a new tap run.
	var tempo := Choreography.tempo_from_taps(_taps)
	if tempo.is_empty():
		status_label.text = "Keep tapping on the beat... (%d)" % _taps.size()
		return
	bpm_spin.value = float(tempo["bpm"])
	offset_spin.value = float(tempo["offset"])
	status_label.text = "Tempo: %s BPM from %d taps" % [str(tempo["bpm"]), _taps.size()]


func _on_speed_slider_value_changed(value: float) -> void:
	chart.card_speed = value / 100.0
	lane.apply_style(EDITOR_CARD_SCALE, chart.card_speed)
	_update_speed_label()
	_changed()


func _update_speed_label() -> void:
	speed_label.text = "Card speed: %.1fx (%.1f s on screen)" % [speed_slider.value / 100.0, lane.look_ahead]


func _on_capture_button_pressed() -> void:
	if _capture_left < 0.0:
		_stop()
		_capture_left = CAPTURE_SECONDS
		status_label.text = "Step back and strike your pose!"


func _capture() -> void:
	capture_button.text = "Capture my pose"
	var frame := PoseService.get_frame()
	if frame == null or PoseService.pose_age_msec() > 500:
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
	_add_pose_item(pose)
	_place(id)


func _on_delete_button_pressed() -> void:
	if chart.remove_move(current_beat()):
		_changed()
		status_label.text = "Removed the pose on beat %s" % str(current_beat())


func _on_clear_button_pressed() -> void:
	chart.moves.clear()
	_changed()
	status_label.text = "All poses removed."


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
	status_label.text = "Saved! Pick this song in Solo Dance and turn on \"My Dance Maker chart\"." if ok else "Couldn't save the chart."
	_dirty = not ok
	return ok


func _autosave() -> void:
	if _dirty and chart != null and not chart.moves.is_empty():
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
	_autosave()
	_stop()
	GameState.go(GameState.SCENE_MENU)
