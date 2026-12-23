extends Control
## Score, grade, per-limb feedback, battle standings and a shareable challenge code.
## In Creator mode the camera picture of your best move is shown next to the grade.

const GRADE_COLORS := {"S": Color(1.0, 0.84, 0.25), "A": Color(0.35, 1.0, 0.55), "B": Color(0.4, 0.8, 1.0),
	"C": Color(0.85, 0.6, 1.0), "D": Color(1.0, 0.45, 0.45)}

const RECORD_TAIL_SECONDS := 4.0

@onready var video_label: Label = %VideoLabel
@onready var grade_label: Label = %GradeLabel
@onready var snapshot: TextureRect = %Snapshot
@onready var score_label: Label = %ScoreLabel
@onready var stats_label: Label = %StatsLabel
@onready var battle_label: Label = %BattleLabel
@onready var code_edit: LineEdit = %CodeEdit
@onready var next_button: Button = %NextButton


func _ready() -> void:
	var r := GameState.last_results
	if r.is_empty():
		GameState.go(GameState.SCENE_MENU)
		return
	var letter := str(r["letter"])
	grade_label.text = letter
	grade_label.modulate = GRADE_COLORS.get(letter, Color.WHITE)
	if GameState.best_moment_image != null:
		snapshot.texture = ImageTexture.create_from_image(GameState.best_moment_image)
		snapshot.visible = true
	score_label.text = GameState.current_player_name() + "\n" + tr("%d pts  (%d%%)") % [int(r["score"]), roundi(float(r["ratio"]) * 100.0)]
	stats_label.text = _stats_text(r)
	battle_label.text = _battle_text(r)
	code_edit.text = GameState.make_challenge_code(int(r["score"]))
	# No code for Dance Maker charts (or before the tempo is known).
	$Margin/VBox/CodeTitle.visible = not code_edit.text.is_empty()
	$Margin/VBox/CodeRow.visible = not code_edit.text.is_empty()
	if GameState.has_next_player():
		next_button.text = tr("Next: %s") % GameState.players[GameState.current_player + 1]["name"]
	elif GameState.mode == GameState.Mode.LOCAL_BATTLE:
		next_button.text = "Rematch"
	else:
		next_button.text = "Dance again"
	next_button.grab_focus()
	_setup_video()
	if GameState.smoke_test:
		_smoke.call_deferred()


## The recording keeps running for a few seconds so the video ends on the score.
func _setup_video() -> void:
	var rec := PoseService.recorder
	rec.state_changed.connect(_on_recorder_state)
	if rec.recording:
		_show_video_text("● Recording... saving in a moment")
		await get_tree().create_timer(RECORD_TAIL_SECONDS).timeout
		rec.stop()
	elif not rec.last_error.is_empty():
		_show_video_text(tr("No video: %s") % tr(rec.last_error))


func _exit_tree() -> void:
	PoseService.recorder.stop()  # Leaving early still saves the video.


func _on_recorder_state(state: String, detail: String) -> void:
	match state:
		"saved":
			var text := tr("Video saved to %s") % detail.get_base_dir()
			if not PoseService.recorder.with_sound:
				text += "\n" + tr(ScreenRecorder.SILENT_NOTE)
			_show_video_text(text)
		"error":
			_show_video_text(tr("No video: %s") % tr(detail))


func _show_video_text(text: String) -> void:
	video_label.text = text
	video_label.visible = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_on_menu_pressed()


func _stats_text(r: Dictionary) -> String:
	var counts: Array = r["counts"]
	var lines := PackedStringArray()
	lines.append("PERFECT %d    GREAT %d" % [counts[0], counts[1]])
	lines.append("GOOD %d    MISS %d" % [counts[2], counts[3]])
	lines.append(tr("Max combo: %d / %d") % [int(r["max_combo"]), int(r["moves"])])
	var weakest := int(r["weakest_limb"])
	if weakest >= 0:
		var limbs: PackedFloat32Array = r["limb_averages"]
		if limbs[weakest] < 0.9:
			lines.append(tr("Practice: %s (%d%%)") % [tr(Body.LIMB_NAMES[weakest]), roundi(limbs[weakest] * 100.0)])
		else:
			lines.append(tr("Every limb on point!"))
	if r.get("demo", false):
		lines.append(tr("(Demo dancer - no camera connected)"))
	elif r.get("live_camera", false):
		lines.append(tr("Danced live on camera!"))
	return "\n".join(lines)


func _battle_text(r: Dictionary) -> String:
	match GameState.mode:
		GameState.Mode.VS_CPU:
			var rival: Dictionary = r.get("rival", {})
			if rival.is_empty():
				return ""
			var mine := int(r["score"])
			var theirs := int(rival["score"])
			var verdict := tr("YOU WIN!") if mine > theirs else (tr("DRAW!") if mine == theirs else tr("CPU Idol wins - try again!"))
			return tr("You %d  vs  CPU Idol %d") % [mine, theirs] + "\n" + verdict
		GameState.Mode.CHALLENGE:
			var target := int(GameState.challenge.get("score", 0))
			var diff := int(r["score"]) - target
			return (tr("Challenge beaten by %d points!") % diff) if diff > 0 else (tr("%d points short. Try again!") % -diff)
		GameState.Mode.LOCAL_BATTLE:
			var lines := PackedStringArray()
			var standings := GameState.standings()
			for i in standings.size():
				var p: Dictionary = standings[i]
				lines.append("%d. %s  %d" % [i + 1, p["name"], int(p["results"]["score"])])
			if not GameState.has_next_player() and not standings.is_empty():
				lines.insert(0, tr("%s WINS THE BATTLE!") % standings[0]["name"])
			return "\n".join(lines)
	return ""


func _on_next_pressed() -> void:
	if GameState.has_next_player():
		GameState.next_player()
	elif GameState.mode == GameState.Mode.LOCAL_BATTLE:
		GameState.restart_battle()
	GameState.go(GameState.SCENE_STAGE)


func _on_copy_pressed() -> void:
	DisplayServer.clipboard_set(code_edit.text)
	code_edit.select_all()


func _on_menu_pressed() -> void:
	GameState.go(GameState.SCENE_MENU)


func _smoke() -> void:
	await get_tree().create_timer(0.5).timeout
	if GameState.mode == GameState.Mode.VS_CPU:
		GameState.start_session(GameState.Mode.LOCAL_BATTLE)
		var names: Array[String] = ["Ana", "Ben"]
		GameState.setup_players(names)
		GameState.go(GameState.SCENE_SONG_SELECT)
	elif GameState.has_next_player():
		_on_next_pressed()
	else:
		var code := code_edit.text
		var decoded := ChallengeCode.decode(code)
		if not decoded["ok"]:
			printerr("[smoke] challenge code failed to decode: %s" % code)
			get_tree().quit(1)
			return
		print("[smoke] challenge code %s" % code)
		print("[smoke] SMOKE TEST PASSED")
		get_tree().quit(0)
