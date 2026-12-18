extends TestCase


func test_still_pose_stays_put_and_jitter_shrinks() -> void:
	var s := PoseSmoother.new()
	var base := PoseFrame.from_angles(Body.standing_angles(), Vector2(0.37, 0.56), 0.2, 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var raw_err := 0.0
	var out_err := 0.0
	for i in 60:
		var f := base.copy()
		f.timestamp = i / 30.0
		for j in Body.JOINT_COUNT:
			f.points[j] += Vector2(rng.randf_range(-0.01, 0.01), rng.randf_range(-0.01, 0.01))
		var o := s.filter(f)
		if i > 10:
			raw_err += f.points[Body.Joint.L_WRIST].distance_to(base.points[Body.Joint.L_WRIST])
			out_err += o.points[Body.Joint.L_WRIST].distance_to(base.points[Body.Joint.L_WRIST])
	assert_true(out_err < raw_err * 0.8, "jitter reduced (%.4f vs %.4f)" % [out_err, raw_err])
