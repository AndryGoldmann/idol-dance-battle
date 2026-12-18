extends TestCase

var lib := PoseLibrary.load_default()


func _frame_for(id: String) -> PoseFrame:
	return PoseFrame.from_angles(lib.get_pose(id)["angles"], Vector2(0.37, 0.56), 0.2, 0.0)


func test_exact_pose_scores_full() -> void:
	for id in ["star_t", "victory_v", "big_heart", "side_kick_left", "knee_lift_right"]:
		var ev := PoseMatcher.evaluate(_frame_for(id), lib.get_pose(id))
		assert_near(ev["score"], 1.0, 0.001, id)
		assert_eq(ev["hint"], "", "no hint for perfect %s" % id)


func test_wrong_arm_gets_hint() -> void:
	# Player does "ready" (arms down) but the target is "wave_left" (left hand up).
	var ev := PoseMatcher.evaluate(_frame_for("ready"), lib.get_pose("wave_left"))
	assert_true(ev["score"] < 0.8, "score drops, got %.2f" % ev["score"])
	assert_true(ev["worst_bone"] in [Body.Bone.L_UPPER_ARM, Body.Bone.L_FOREARM], "a left-arm bone is worst")
	assert_true(String(ev["hint"]).contains("left arm"), "hint mentions left arm: %s" % ev["hint"])
	var limbs: PackedFloat32Array = ev["limb_scores"]
	assert_true(limbs[Body.Limb.RIGHT_ARM] > 0.95, "right arm fine")
	assert_true(limbs[Body.Limb.LEFT_ARM] < 0.6, "left arm wrong")


func test_correction_hints() -> void:
	assert_eq(PoseMatcher.correction_hint(Body.Bone.L_UPPER_ARM, 180.0, 0.0), "Raise left arm")
	assert_eq(PoseMatcher.correction_hint(Body.Bone.R_UPPER_ARM, 0.0, 180.0), "Lower right arm")
	assert_eq(PoseMatcher.correction_hint(Body.Bone.L_THIGH, 180.0, 230.0), "Left leg wider")
	assert_eq(PoseMatcher.correction_hint(Body.Bone.R_THIGH, 150.0, 178.0), "Right leg closer")
	assert_eq(PoseMatcher.correction_hint(Body.Bone.TORSO, 0.0, 340.0), "Lean left")


func test_roll_offset_compensates_tilted_phone() -> void:
	var angles: PackedFloat32Array = lib.get_pose("star_t")["angles"].duplicate()
	for b in Body.BONE_COUNT:
		angles[b] = fposmod(angles[b] + 12.0, 360.0)  # phone rolled 12 degrees
	var f := PoseFrame.from_angles(angles, Vector2(0.37, 0.56), 0.2, 0.0)
	var raw: float = PoseMatcher.evaluate(f, lib.get_pose("star_t"))["score"]
	var fixed: float = PoseMatcher.evaluate(f, lib.get_pose("star_t"), 12.0)["score"]
	assert_near(fixed, 1.0, 0.001, "compensated")
	assert_true(fixed >= raw, "compensation never hurts")


func test_hidden_limb_reported() -> void:
	var f := _frame_for("side_kick_left")
	f.visibility[Body.Joint.L_ANKLE] = 0.0
	var ev := PoseMatcher.evaluate(f, lib.get_pose("side_kick_left"))
	assert_true((ev["missing_limbs"] as Array).has(Body.Limb.LEFT_LEG), "left leg missing")
	assert_true(String(ev["hint"]).contains("left leg"), "hint: %s" % ev["hint"])
	assert_true(ev["score"] < 0.9, "hidden limb costs points")


func test_null_frame() -> void:
	var ev := PoseMatcher.evaluate(null, lib.get_pose("star_t"))
	assert_near(ev["score"], 0.0, 0.0001)


func test_one_wrong_limb_costs_the_perfect() -> void:
	# Everything right except the left arm, which is 50 degrees off: GREAT/GOOD, not PERFECT.
	var pose := lib.get_pose("star_t")
	var angles: PackedFloat32Array = pose["angles"].duplicate()
	angles[Body.Bone.L_UPPER_ARM] = fposmod(angles[Body.Bone.L_UPPER_ARM] + 50.0, 360.0)
	angles[Body.Bone.L_FOREARM] = fposmod(angles[Body.Bone.L_FOREARM] + 50.0, 360.0)
	var frame := PoseFrame.from_angles(angles, Vector2(0.37, 0.56), 0.2, 0.0)
	var score: float = PoseMatcher.evaluate(frame, pose)["score"]
	assert_true(Judge.grade_for(score) != Judge.Grade.PERFECT, "one wrong arm is not PERFECT (%.2f)" % score)
	assert_true(Judge.grade_for(score) != Judge.Grade.MISS, "but it still counts (%.2f)" % score)
	# Small errors everywhere (sensor noise, 12 degrees) stay PERFECT.
	var noisy: PackedFloat32Array = pose["angles"].duplicate()
	for b in Body.BONE_COUNT:
		noisy[b] = fposmod(noisy[b] + (12.0 if b % 2 == 0 else -12.0), 360.0)
	var calm := PoseFrame.from_angles(noisy, Vector2(0.37, 0.56), 0.2, 0.0)
	assert_eq(Judge.grade_for(PoseMatcher.evaluate(calm, pose)["score"]), Judge.Grade.PERFECT, "noise tolerated")
