extends TestCase

var lib := PoseLibrary.load_default()


func _gen(bpm: float, difficulty: int, chart_seed: int) -> Choreography:
	return ChoreographyGenerator.generate(lib, bpm, 0.31, 180.0, difficulty, chart_seed, 8, "song", "Song")


func test_deterministic() -> void:
	var a := _gen(128.0, 1, 4242)
	var b := _gen(128.0, 1, 4242)
	assert_eq(a.moves.size(), b.moves.size(), "same length")
	assert_eq(JSON.stringify(a.to_dict()), JSON.stringify(b.to_dict()), "identical charts")
	var c := _gen(128.0, 1, 4243)
	assert_true(JSON.stringify(a.moves) != JSON.stringify(c.moves), "different seed, different chart")


func test_moves_fit_song_and_difficulty() -> void:
	for d in 3:
		for bpm in [72.0, 100.0, 128.0, 174.0]:
			var c := _gen(bpm, d, 7)
			assert_true(c.moves.size() > 10, "enough moves d=%d bpm=%d" % [d, bpm])
			var allowed := lib.ids_for_difficulty(d)
			var prev_end := -INF
			for m in c.moves:
				var t: float = m["time"]
				assert_true(lib.has_pose(m["pose"]), "pose exists")
				assert_true(allowed.has(m["pose"]), "pose %s allowed at difficulty %d" % [m["pose"], d])
				assert_true(t >= c.time_of_beat(8) - 0.001, "after start beat")
				assert_true(t + c.hold_seconds(m) <= 180.0 - 2.0, "before song end")
				assert_true(t - prev_end >= ChoreographyGenerator.MIN_GAP_SECONDS[d] - 0.001,
					"gap respected d=%d bpm=%d (%.2f)" % [d, bpm, t - prev_end])
				prev_end = t + c.hold_seconds(m)


func test_mirrored_phrases_exist() -> void:
	var c := _gen(120.0, 2, 99)
	var mirrored := 0
	for i in range(0, c.moves.size() - 7, 4):
		var same := true
		for k in 4:
			var a: String = c.moves[i + k]["pose"]
			var b: String = c.moves[i + 4 + k]["pose"]
			if ChoreographyGenerator.mirror_of(lib, a) != b:
				same = false
		if same:
			mirrored += 1
	assert_true(mirrored >= 2, "pop-style mirrored phrases appear (%d)" % mirrored)


func test_dict_roundtrip() -> void:
	var a := _gen(128.0, 0, 1)
	var b := Choreography.from_dict(a.to_dict())
	assert_eq(b.moves.size(), a.moves.size())
	assert_near(b.bpm, 128.0, 0.0001)
	assert_eq(b.next_move_index(-100.0), 0, "binary search start")
	assert_eq(b.next_move_index(10000.0), b.moves.size(), "binary search end")
