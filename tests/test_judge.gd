extends TestCase

var lib := PoseLibrary.load_default()


func _run(chart: Choreography, skill: float, with_frames := true) -> Judge:
	var judge := Judge.new(chart, lib)
	var dancer := SimulatedDancer.new(lib, chart, skill, 3)
	var t := 0.0
	var dt := 1.0 / 30.0
	while t < chart.last_move_end() + 1.0:
		var frame := dancer.update(t, dt)
		judge.update(t, frame if with_frames else null)
		t += dt
	judge.finish()
	return judge


func _chart() -> Choreography:
	return ChoreographyGenerator.generate(lib, 120.0, 0.0, 60.0, 1, 5, 8, "t", "t")


func test_skilled_dancer_scores_high() -> void:
	var j := _run(_chart(), 1.0)
	var r := j.results()
	assert_true(r["ratio"] >= 0.85, "ratio %.3f" % r["ratio"])
	assert_true(j.counts[Judge.Grade.MISS] == 0, "no misses: %s" % str(j.counts))
	assert_true(r["letter"] in ["S", "A"], "grade %s" % r["letter"])


func test_skill_orders_scores() -> void:
	var good := _run(_chart(), 0.95).score
	var weak := _run(_chart(), 0.15).score
	assert_true(good > weak, "good %d > weak %d" % [good, weak])


func test_no_player_all_miss() -> void:
	var j := _run(_chart(), 1.0, false)
	assert_eq(j.score, 0, "no score without a body")
	assert_eq(j.counts[Judge.Grade.MISS], j.chart.moves.size(), "every move missed")
	assert_eq(j.max_combo, 0)


func test_every_move_judged_once() -> void:
	var c := _chart()
	var j := Judge.new(c, lib)
	var count := [0]
	j.move_judged.connect(func(_i: int, _g: int, _a: float, _p: int) -> void: count[0] += 1)
	j.update(0.0, null)
	j.finish()
	j.finish()
	assert_eq(count[0], c.moves.size(), "judged once each")
	assert_true(j.is_finished(), "finished")


## Hard's bursts: the ghost moves on to the next pose right after a beat, not when its late window ends.
func test_guide_follows_fast_moves() -> void:
	var c := Choreography.new()
	c.bpm = 120.0
	for beat: float in [4.0, 5.0, 8.0]:  # 2.0 s, 2.5 s, 4.0 s
		c.set_move(beat, "ready")
	var j := Judge.new(c, lib)
	var expected := {1.6: 0, 2.05: 0, 2.15: 1, 2.5: 1, 2.7: 1, 3.6: 2}
	for t: float in expected:
		j.update(t, null)
		assert_eq(j.current_move, expected[t], "guide at %.2f s" % t)


func test_timing_and_points() -> void:
	assert_near(Judge.timing_factor(0.0), 1.0, 0.0001)
	assert_near(Judge.timing_factor(-Judge.EARLY_WINDOW), 0.8, 0.0001)
	assert_eq(Judge.grade_for(0.9), Judge.Grade.PERFECT)
	assert_eq(Judge.grade_for(0.1), Judge.Grade.MISS)
	assert_eq(Judge.points_for(Judge.Grade.PERFECT, 0), 1000)
	assert_eq(Judge.points_for(Judge.Grade.PERFECT, 1000), 1500, "combo bonus capped at +50%")


func test_cpu_skill_changes_the_result() -> void:
	# The CPU difficulty slider must matter: more skill, clearly more points.
	var chart := _chart()
	var low := _run(chart, 0.2).score_ratio()
	var mid := _run(chart, 0.6).score_ratio()
	var top := _run(chart, 1.0).score_ratio()
	assert_true(low + 0.1 < mid, "skill 0.2 (%.2f) well below 0.6 (%.2f)" % [low, mid])
	assert_true(mid + 0.05 < top, "skill 0.6 (%.2f) below 1.0 (%.2f)" % [mid, top])
	assert_true(top >= 0.95, "a flawless dancer scores ~100%% (%.2f)" % top)


func test_simulated_dancer_is_deterministic_per_seed() -> void:
	var chart := _chart()
	var a := SimulatedDancer.new(lib, chart, 0.6, 5)
	var b := SimulatedDancer.new(lib, chart, 0.6, 5)
	var c := SimulatedDancer.new(lib, chart, 0.6, 6)
	var same := true
	var differs := false
	for i in 300:
		var t := i * 0.1
		var fa := a.update(t, 0.1).bone_angles()
		var fb := b.update(t, 0.1).bone_angles()
		var fc := c.update(t, 0.1).bone_angles()
		same = same and fa == fb
		differs = differs or fa != fc
	assert_true(same, "same seed, same dance (fair replays and challenges)")
	assert_true(differs, "different seeds dance differently")


func test_setup_forgets_old_chart() -> void:
	var chart := _chart()
	var d := SimulatedDancer.new(lib, chart, 0.3, 9)
	for i in 100:
		d.update(i * 0.1, 0.1)
	d.setup(chart, 1.0, 9)
	var fresh := SimulatedDancer.new(lib, chart, 1.0, 9)
	assert_eq(d.target_angles(20.0), fresh.target_angles(20.0), "plans are rebuilt after setup()")


func test_limb_stats_use_the_judged_moment() -> void:
	# A flawless run must not report a weak limb just because limbs travel between poses.
	var r := _run(_chart(), 1.0).results()
	var limbs: PackedFloat32Array = r["limb_averages"]
	for l in Body.LIMB_COUNT:
		if limbs[l] >= 0.0:
			assert_true(limbs[l] >= 0.9, "%s %.2f" % [Body.LIMB_NAMES[l], limbs[l]])
	var none := _run(_chart(), 1.0, false).results()
	var zero: PackedFloat32Array = none["limb_averages"]
	assert_near(zero[Body.Limb.LEFT_ARM], 0.0, 0.001, "missed moves count as 0 for their limbs")
