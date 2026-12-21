extends TestCase
## Dance Maker charts, pose-card size/speed and the screen recorder's file names.

var lib := PoseLibrary.load_default()


func _chart() -> Choreography:
	var c := Choreography.new()
	c.song_id = "file_1234abcd"
	c.bpm = 120.0
	c.offset = 0.5
	c.custom = true
	return c


func test_place_replace_and_remove_moves() -> void:
	var c := _chart()
	c.set_move(4.0, "star")
	c.set_move(2.0, "ready")
	c.set_move(4.0, "ready")
	assert_eq(c.moves.size(), 2, "same beat replaces the pose")
	assert_eq(str(c.moves[0]["pose"]), "ready", "moves stay sorted by beat")
	assert_near(float(c.moves[1]["time"]), 0.5 + 4.0 * 0.5, 0.0001, "time follows the beat")
	assert_true(c.remove_move(2.0), "remove an existing move")
	assert_true(not c.remove_move(3.0), "nothing on beat 3")
	assert_eq(c.moves.size(), 1)


func test_tempo_change_retimes_moves() -> void:
	var c := _chart()
	c.set_move(8.0, "ready")
	c.bpm = 60.0
	c.offset = 1.0
	c.retime()
	assert_near(float(c.moves[0]["time"]), 9.0, 0.0001, "beat 8 at 60 BPM starting at 1 s")


func test_custom_chart_round_trip_keeps_captured_poses() -> void:
	var c := _chart()
	c.card_speed = 1.5
	var angles := Body.standing_angles()
	angles[Body.Bone.L_UPPER_ARM] = 270.0
	var pose := Choreography.make_custom_pose(angles, "my_1", "My move 1")
	assert_true(not pose.is_empty(), "a fully seen pose is accepted")
	c.custom_poses.append(pose)
	c.set_move(1.0, "my_1")
	var back := Choreography.from_dict(JSON.parse_string(JSON.stringify(c.to_dict())))
	assert_true(back.custom, "custom flag survives JSON")
	assert_near(back.card_speed, 1.5, 0.0001, "card speed survives JSON")
	assert_eq(back.custom_poses.size(), 1, "captured pose survives JSON")
	var p: Dictionary = back.custom_poses[0]
	assert_near((p["angles"] as PackedFloat32Array)[Body.Bone.L_UPPER_ARM], 270.0, 0.001)
	assert_eq((p["mask"] as PackedByteArray).count(1), Body.BONE_COUNT)


func test_generated_charts_keep_their_old_format() -> void:
	var c := ChoreographyGenerator.generate(lib, 120.0, 0.0, 60.0, 1, 7, 8, "x", "X")
	assert_true(not c.to_dict().has("custom_poses"), "no Dance Maker fields in generated charts")


func test_captured_pose_needs_enough_body() -> void:
	var angles := PackedFloat32Array()
	angles.resize(Body.BONE_COUNT)
	angles.fill(NAN)
	assert_true(Choreography.make_custom_pose(angles, "a", "A").is_empty(), "nothing seen")
	angles[Body.Bone.TORSO] = 0.0
	angles[Body.Bone.L_UPPER_ARM] = 90.0
	angles[Body.Bone.R_UPPER_ARM] = 270.0
	assert_true(Choreography.make_custom_pose(angles, "a", "A").is_empty(), "too few bones")
	angles[Body.Bone.L_FOREARM] = 90.0
	angles[Body.Bone.R_FOREARM] = 270.0
	var pose := Choreography.make_custom_pose(angles, "a", "A")
	assert_eq((pose["mask"] as PackedByteArray).count(1), 5, "only seen bones are scored")
	var lib2 := PoseLibrary.new()
	lib2.add_custom(pose)
	assert_true(lib2.has_pose("a"), "library learns the captured pose")
	assert_true(not lib2.ids_for_difficulty(2).has("a"), "never used by generated charts")


func test_tap_tempo() -> void:
	var taps: Array[float] = []
	for i in 8:
		taps.append(1.25 + i * 0.5 + (0.02 if i % 2 == 0 else -0.02))
	var tempo := Choreography.tempo_from_taps(taps)
	assert_near(float(tempo["bpm"]), 120.0, 1.0, "120 BPM from slightly uneven taps")
	assert_near(float(tempo["offset"]), 0.25, 0.03, "beat phase")
	var few: Array[float] = [0.0, 0.5, 1.0]
	assert_true(Choreography.tempo_from_taps(few).is_empty(), "needs 4 taps")
	var slow: Array[float] = [0.0, 3.0, 6.0, 9.0]
	assert_true(Choreography.tempo_from_taps(slow).is_empty(), "too slow to be a beat")


func test_card_size_and_speed() -> void:
	assert_near(MoveLane.look_ahead_for(1.0), MoveLane.BASE_LOOK_AHEAD, 0.0001)
	assert_near(MoveLane.look_ahead_for(2.0), MoveLane.BASE_LOOK_AHEAD / 2.0, 0.0001, "faster = less look-ahead")
	assert_near(MoveLane.look_ahead_for(9.0), MoveLane.BASE_LOOK_AHEAD / MoveLane.MAX_SPEED, 0.0001, "clamped")
	assert_near(MoveLane.height_for(0.7), MoveLane.BASE_HEIGHT, 0.0001, "small cards keep the lane height")
	assert_true(MoveLane.height_for(1.5) >= MoveLane.BASE_CARD_SIZE.y * 1.5, "big cards fit in the lane")


func test_custom_chart_path_and_video_name() -> void:
	var game_state: GDScript = load("res://autoload/game_state.gd")
	assert_eq(game_state.call("chart_path", "file_1234abcd"), "user://charts/file_1234abcd.json")
	assert_true(not str(game_state.call("chart_path", "a/b:c")).contains(":c"), "unsafe characters removed")
	var dt := {"year": 2026, "month": 12, "day": 21, "hour": 9, "minute": 5, "second": 3}
	assert_eq(ScreenRecorder.video_name("Neon Heartbeat!", dt), "IdolDanceBattle_Neon_Heartbeat_20261221_090503")
	assert_eq(ScreenRecorder.video_name("", dt), "IdolDanceBattle_20261221_090503")
