extends TestCase


func test_angle_convention() -> void:
	assert_near(Body.dir_to_angle(Vector2(0, -1)), 0.0, 0.001, "up")
	assert_near(Body.dir_to_angle(Vector2(1, 0)), 90.0, 0.001, "screen right")
	assert_near(Body.dir_to_angle(Vector2(0, 1)), 180.0, 0.001, "down")
	assert_near(Body.dir_to_angle(Vector2(-1, 0)), 270.0, 0.001, "screen left")
	for a in [0.0, 33.0, 90.0, 181.0, 359.0]:
		assert_near(Body.dir_to_angle(Body.angle_to_dir(a)), a, 0.01, "roundtrip %s" % a)


func test_angle_diff_wraps() -> void:
	assert_near(Body.angle_diff(10.0, 350.0), 20.0, 0.001)
	assert_near(Body.angle_diff(350.0, 10.0), -20.0, 0.001)
	assert_near(absf(Body.angle_diff(0.0, 180.0)), 180.0, 0.001)


func test_only_body_landmarks() -> void:
	assert_eq(Body.MEDIAPIPE_INDEX.size(), Body.JOINT_COUNT, "joint count")
	for idx in Body.MEDIAPIPE_INDEX:
		assert_true((idx >= 11 and idx <= 16) or (idx >= 23 and idx <= 32), "landmark %d is face/finger" % idx)
	assert_eq(Body.PACKET_SIZE, Body.PACKET_HEADER + Body.JOINT_COUNT * 3, "packet size")


func test_mirror_is_involution() -> void:
	var a := PackedFloat32Array([5, 300, 20, 60, 90, 200, 180, 210, 170, 175, 150])
	var back := Body.mirror_angles(Body.mirror_angles(a))
	for i in Body.BONE_COUNT:
		assert_near(back[i], a[i], 0.001, "bone %d" % i)
	var m := Body.mirror_angles(a)
	assert_near(m[Body.Bone.R_UPPER_ARM], 60.0, 0.001, "left 300 -> right 60")


func test_forward_kinematics_matches_angles() -> void:
	var angles := Body.standing_angles()
	angles[Body.Bone.L_UPPER_ARM] = 270.0
	angles[Body.Bone.R_FOREARM] = 0.0
	var f := PoseFrame.from_angles(angles, Vector2(0.4, 0.6), 0.2, 1.0)
	for b in Body.BONE_COUNT:
		assert_near(f.bone_angle(b), angles[b], 0.05, "bone %s" % Body.BONE_KEYS[b])
	assert_near(f.torso_length(), 0.2, 0.0001, "torso length")
	assert_true(f.points[Body.Joint.L_SHOULDER].x < f.points[Body.Joint.R_SHOULDER].x, "mirror view: left shoulder on screen left")


func test_packet_roundtrip() -> void:
	var f := PoseFrame.from_angles(Body.standing_angles(), Vector2(0.3, 0.55), 0.21, 2.5, 0.75)
	f.visibility[Body.Joint.L_TOE] = 0.2
	var g := PoseFrame.from_packet(f.to_packet())
	assert_true(g != null, "packet parsed")
	assert_near(g.timestamp, 2.5, 0.0001, "timestamp")
	for j in Body.JOINT_COUNT:
		assert_near(g.points[j].distance_to(f.points[j]), 0.0, 0.0001, "joint %d" % j)
	assert_near(g.visibility[Body.Joint.L_TOE], 0.2, 0.0001, "visibility")
	assert_true(PoseFrame.from_packet(PackedFloat32Array([1, 2, 3])) == null, "short packet rejected")


func test_framing_hint() -> void:
	var f := PoseFrame.from_angles(Body.standing_angles(), Vector2(0.3, 0.55), 0.21, 0.0)
	assert_true(f.full_body_visible(), "visible")
	assert_eq(f.framing_hint(), "", "no hint when visible")
	f.visibility[Body.Joint.L_ANKLE] = 0.1
	assert_true(not f.full_body_visible(), "ankle hidden")
	assert_true(f.framing_hint().contains("feet"), "asks to show feet")


func test_debug_overlay_text() -> void:
	var text := DebugOverlay.text_for(59.6, 28.0, 33, 21.4, "Phone camera")
	assert_true(text.contains("FPS 60"), text)
	assert_true(text.contains("tracking 28/s"), text)
	assert_true(text.contains("pose age 33 ms"), text)
	assert_true(text.contains("phone pose model 21 ms"), text)
	var pc := DebugOverlay.text_for(60.0, 0.0, -1, -1.0, "Demo dancer (no camera)")
	assert_true(pc.contains("pose age -") and not pc.contains("phone pose model"), pc)
