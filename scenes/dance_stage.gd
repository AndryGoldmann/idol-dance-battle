extends Control
## The dance stage: framing check -> (tempo detection for new songs) -> dance -> results.
##
## The phone sits 2-3 m away, so everything the player must read is big: the target pose
## (ghost over your own body + cards sliding into the NOW circle), a one-line correction
## ("Raise left arm") with an arrow on the limb, and limb colors (green/yellow/red).

enum State { CALIBRATING, LISTENING, PLAYING, FINISHED }

const CALIBRATION_HOLD := 1.2
const ALLOW_SKIP_AFTER := 5.0
const GHOST_LEAD := 1.6
const REPLAY_FPS := 15.0
const JUDGMENT_COLORS: Array[Color] = [Color(1.0, 0.84, 0.25), Color(0.35, 1.0, 0.55), Color(0.4, 0.8, 1.0), Color(1.0, 0.3, 0.35)]

@onready var conductor: Conductor = %Conductor
@onready var camera_preview: TextureRect = %CameraPreview
@onready var player_view: SkeletonView = %PlayerView
@onready var rival_view: SkeletonView = %RivalView
@onready var move_lane: MoveLane = %MoveLane
@onready var score_label: Label = %ScoreLabel
@onready var combo_label: Label = %ComboLabel
@onready var player_tag: Label = %PlayerTag
@onready var rival_label: Label = %RivalLabel
@onready var song_progress: ProgressBar = %SongProgress
@onready var judgment_label: Label = %JudgmentLabel
@onready var pose_name_label: Label = %PoseNameLabel
@onready var hint_label: Label = %HintLabel
@onready var center_message: Label = %CenterMessage
@onready var pause_panel: PanelContainer = %PausePanel

var library: PoseLibrary
var chart: Choreography
var judge: Judge
var rival: SimulatedDancer
var rival_judge: Judge
var state := State.CALIBRATING

var _state_time := 0.0
var _calib_time := 0.0
var _roll_samples := PackedFloat32Array()
var _paused := false
var _judgment_tween: Tween
var _replay := PackedFloat32Array()
var _replay_timer := 0.0
var _last_t := 0.0


func _ready() -> void:
	library = PoseLibrary.load_default()
	pause_panel.visible = false
	judgment_label.text = ""
	hint_label.text = ""
	pose_name_label.text = ""
	combo_label.text = ""
	score_label.text = "0"
	player_tag.text = GameState.current_player_name()
	var vs_cpu := GameState.mode == GameState.Mode.VS_CPU
	rival_view.visible = vs_cpu
	rival_label.visible = vs_cpu or GameState.mode == GameState.Mode.CHALLENGE
	if GameState.mode == GameState.Mode.CHALLENGE:
		rival_label.text = "Score to beat: %d" % int(GameState.challenge.get("score", 0))
	camera_preview.visible = bool(GameState.settings["show_camera"])

	var stream := GameState.load_stream(GameState.song)
	if stream == null:
		center_message.text = "Couldn't load this song."
		state = State.FINISHED
		await get_tree().create_timer(2.0).timeout
		GameState.go(GameState.SCENE_SONG_SELECT)
		return
	conductor.setup(stream)
	conductor.user_offset = float(GameState.settings["audio_offset_ms"]) / 1000.0
	if GameState.smoke_test:
		conductor.force_wall_clock = true
		conductor.speed = GameState.smoke_speed
	conductor.tempo_detected.connect(_on_tempo_detected)
	conductor.finished.connect(_on_song_finished)
	chart = GameState.build_chart(library, conductor.song_length())
	if chart != null:
		_setup_chart()
	_enter(State.CALIBRATING)


func _setup_chart() -> void:
	judge = Judge.new(chart, library)
	judge.move_judged.connect(_on_move_judged)
	move_lane.chart = chart
	move_lane.library = library
	move_lane.grades = judge.move_grades
	if GameState.mode == GameState.Mode.VS_CPU:
		rival = SimulatedDancer.new(library, chart, float(GameState.settings["cpu_skill"]), 77)
		rival_judge = Judge.new(chart, library)
	if PoseService.is_demo():
		# Each demo "player" dances a little differently, so local battles don't always tie.
		PoseService.set_demo_chart(chart, 0.9, conductor.song_time, conductor.speed, 11 + GameState.current_player * 31)


func _enter(new_state: State) -> void:
	state = new_state
	_state_time = 0.0
	if GameState.smoke_test:
		print("[smoke] stage state: %s" % State.keys()[new_state])


func _process(delta: float) -> void:
	if _paused or state == State.FINISHED:
		return
	_state_time += delta
	var frame := PoseService.get_frame()
	player_view.set_frame(frame)
	if camera_preview.visible:
		camera_preview.texture = PoseService.preview_texture()
	match state:
		State.CALIBRATING:
			_update_calibration(frame, delta)
		State.LISTENING:
			_update_listening()
		State.PLAYING:
			_update_playing(frame, delta)


func _update_calibration(frame: PoseFrame, delta: float) -> void:
	player_view.ghost_pose = library.get_pose("ready")
	if frame != null and frame.full_body_visible():
		_calib_time += delta
		_roll_samples.append(frame.bone_angle(Body.Bone.TORSO))
		center_message.text = "Great! Hold still... %d%%" % int(100.0 * minf(_calib_time / CALIBRATION_HOLD, 1.0))
		if _calib_time >= CALIBRATION_HOLD:
			_finish_calibration()
		return
	_calib_time = maxf(0.0, _calib_time - delta)
	var msg := frame.framing_hint() if frame != null else "Lean your phone against something, step back 2-3 m\nso your whole body fits on screen"
	if _state_time > ALLOW_SKIP_AFTER:
		msg += "\n\n(Tap to start anyway)"
	center_message.text = msg


func _finish_calibration() -> void:
	var torso := PackedFloat32Array()
	for a in _roll_samples:
		if not is_nan(a):
			torso.append(a)
	var roll := PoseService.calibrate_roll(torso)
	player_view.ghost_roll = roll
	if judge != null:
		judge.roll_offset = roll
	conductor.play()
	if chart == null:
		conductor.start_listening()
		_enter(State.LISTENING)
	else:
		_enter(State.PLAYING)


func _update_listening() -> void:
	center_message.text = "Feel the beat!\nListening to the song's tempo..."
	pose_name_label.text = "Free style"
	song_progress.value = conductor.song_time() / maxf(conductor.song_length(), 1.0)


func _on_tempo_detected(bpm: float, offset: float, confidence: float) -> void:
	var beat_len := 60.0 / bpm
	var now := conductor.song_time()
	var first_beat := ceili((now + 2.0 - offset) / beat_len)
	var start_beat := ceili(first_beat / 4.0) * 4  # Start on a bar line.
	GameState.store_detected_tempo(bpm, offset, start_beat)
	chart = GameState.build_chart(library, conductor.song_length())
	_setup_chart()
	judge.roll_offset = PoseService.roll_offset
	_show_judgment("%d BPM" % roundi(bpm), Color(1, 1, 1) if confidence >= BeatDetector.CONFIDENT else Color(1, 0.8, 0.4))
	_enter(State.PLAYING)


func _update_playing(frame: PoseFrame, delta: float) -> void:
	var t := conductor.song_time()
	var dt_song := maxf(t - _last_t, 0.0)
	_last_t = t
	judge.update(t, frame)
	if rival != null:
		var rival_frame := rival.update(t, dt_song if dt_song > 0.0 else delta)
		rival_judge.update(t, rival_frame)
		rival_view.set_frame(rival_frame)
		rival_label.text = "CPU Idol: %d" % rival_judge.score
	move_lane.song_time = t
	move_lane.queue_redraw()
	score_label.text = "%d" % judge.score
	combo_label.text = "%d COMBO" % judge.combo if judge.combo >= 3 else ""
	song_progress.value = t / maxf(conductor.song_length(), 1.0)
	_update_guidance(t)
	_record_replay(frame, delta)
	if judge.is_finished() and t > chart.last_move_end() + 1.5:
		_finish()


func _update_guidance(t: float) -> void:
	var idx := judge.current_move
	if idx < 0:
		idx = chart.next_move_index(t)
	if idx >= chart.moves.size():
		player_view.ghost_pose = {}
		pose_name_label.text = ""
		hint_label.text = ""
		player_view.limb_scores = PackedFloat32Array()
		player_view.hint_bone = -1
		center_message.text = ""
		return
	var m: Dictionary = chart.moves[idx]
	var pose := library.get_pose(str(m["pose"]))
	var until := float(m["time"]) - t
	player_view.ghost_pose = pose if until < GHOST_LEAD else {}
	pose_name_label.text = str(pose.get("name", "")) if until < GHOST_LEAD else ""
	if idx == 0 and until > 0.0:
		var beats_left := ceili(until / chart.beat_length())
		center_message.text = "Get ready!" if beats_left > 4 else str(beats_left)
	else:
		center_message.text = ""
	if judge.current_move >= 0 and not judge.last_eval.is_empty():
		var ev := judge.last_eval
		player_view.limb_scores = ev["limb_scores"]
		hint_label.text = str(ev["hint"]) if str(ev["hint"]) != "" else "Nice!"
		var worst: int = ev["worst_bone"]
		player_view.hint_bone = worst
		if worst > 0:
			var errors: PackedFloat32Array = ev["bone_errors"]
			var target: float = (pose["angles"] as PackedFloat32Array)[worst]
			player_view.hint_dir = PoseMatcher.correction_direction(worst, target - errors[worst], target)
	else:
		player_view.limb_scores = PackedFloat32Array()
		player_view.hint_bone = -1
		hint_label.text = str(pose.get("hint", "")) if until < GHOST_LEAD else ""


func _record_replay(frame: PoseFrame, delta: float) -> void:
	_replay_timer += delta
	if _replay_timer < 1.0 / REPLAY_FPS or frame == null:
		return
	_replay_timer = 0.0
	var packet := frame.to_packet()
	packet[0] = conductor.song_time()
	_replay.append_array(packet)


func _on_move_judged(_index: int, grade: int, _accuracy: float, points: int) -> void:
	var text := Judge.GRADE_NAMES[grade]
	if grade != Judge.Grade.MISS:
		text += "\n+%d" % points
	_show_judgment(text, JUDGMENT_COLORS[grade])


func _show_judgment(text: String, color: Color) -> void:
	judgment_label.text = text
	judgment_label.modulate = color
	judgment_label.pivot_offset = judgment_label.size * 0.5
	if _judgment_tween != null:
		_judgment_tween.kill()
	_judgment_tween = create_tween()
	judgment_label.scale = Vector2(1.4, 1.4)
	_judgment_tween.tween_property(judgment_label, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_judgment_tween.tween_interval(0.45)
	_judgment_tween.tween_property(judgment_label, "modulate:a", 0.0, 0.25)


func _on_song_finished() -> void:
	if state == State.PLAYING:
		_finish()
	elif state == State.LISTENING:
		center_message.text = "The song ended before we found the beat.\nTry another song."
		state = State.FINISHED
		await get_tree().create_timer(2.5).timeout
		GameState.go(GameState.SCENE_SONG_SELECT)


func _finish() -> void:
	if state == State.FINISHED:
		return
	state = State.FINISHED
	judge.finish()
	var results := judge.results()
	if rival_judge != null:
		rival_judge.finish()
		results["rival"] = rival_judge.results()
	results["song_title"] = str(GameState.song.get("title", ""))
	results["demo"] = PoseService.is_demo()
	conductor.stop()
	PoseService.clear_demo_chart()
	GameState.record_result(results)
	GameState.save_replay(chart, _replay, results)
	if GameState.smoke_test:
		print("[smoke] %s scored %d (%s), moves=%d, max combo=%d" % [GameState.current_player_name(),
			results["score"], results["letter"], results["moves"], results["max_combo"]])
		if results.has("rival"):
			print("[smoke] CPU idol (skill %.2f) scored %d (%s)" % [float(GameState.settings["cpu_skill"]),
				results["rival"]["score"], results["rival"]["letter"]])
	GameState.go(GameState.SCENE_RESULTS)


func _gui_input(event: InputEvent) -> void:
	var tapped: bool = (event is InputEventScreenTouch and event.pressed) or \
		(event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT)
	if tapped and state == State.CALIBRATING and _state_time > ALLOW_SKIP_AFTER:
		_finish_calibration()
		accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_set_paused(not _paused)
	elif what == NOTIFICATION_APPLICATION_PAUSED and state != State.FINISHED:
		_set_paused(true)


func _set_paused(paused: bool) -> void:
	_paused = paused
	pause_panel.visible = paused
	conductor.set_paused(paused)


func _on_pause_pressed() -> void:
	_set_paused(true)


func _on_resume_pressed() -> void:
	_set_paused(false)


func _on_restart_pressed() -> void:
	conductor.stop()
	PoseService.clear_demo_chart()
	GameState.go(GameState.SCENE_STAGE)


func _on_quit_pressed() -> void:
	conductor.stop()
	PoseService.clear_demo_chart()
	GameState.go(GameState.SCENE_MENU)
