extends TestCase

const RATE := 44100.0


## Synthetic pop beat: kick on every beat, hi-hat on 8ths, quiet noise floor.
func _track(bpm: float, first_beat: float, seconds: float, noise := 0.02) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var n := int(seconds * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var beat := 60.0 / bpm
	for i in n:
		var t := i / RATE
		var since := fposmod(t - first_beat, beat) if t >= first_beat else 99.0
		var kick := 0.8 * exp(-since * 28.0) * sin(TAU * (55.0 + 90.0 * exp(-since * 40.0)) * since)
		var half := fposmod(t - first_beat, beat * 0.5) if t >= first_beat else 99.0
		var hat := 0.08 * exp(-half * 90.0) * rng.randf_range(-1.0, 1.0)
		out[i] = kick + hat + noise * rng.randf_range(-1.0, 1.0)
	return out


func _check(bpm: float, first_beat: float) -> void:
	var d := BeatDetector.new(RATE)
	d.push_mono(_track(bpm, first_beat, 9.0))
	var e := d.estimate()
	assert_near(e["bpm"], bpm, 0.5, "bpm for %s" % bpm)
	var beat := 60.0 / bpm
	var expected := fposmod(first_beat, beat)
	var err := absf(wrapf(float(e["offset"]) - expected, -beat * 0.5, beat * 0.5))
	assert_true(err < 0.03, "offset error %.3fs at %s BPM (got %.3f, expected %.3f)" % [err, bpm, e["offset"], expected])
	assert_true(e["confidence"] >= BeatDetector.CONFIDENT, "confident at %s BPM (%.2f)" % [bpm, e["confidence"]])


func test_detects_common_pop_tempos() -> void:
	_check(128.0, 0.25)
	_check(100.0, 0.61)
	_check(140.0, 0.1)
	_check(95.0, 1.0)


func test_noise_is_not_confident() -> void:
	var d := BeatDetector.new(RATE)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var noise := PackedFloat32Array()
	noise.resize(int(8.0 * RATE))
	for i in noise.size():
		noise[i] = rng.randf_range(-0.3, 0.3)
	d.push_mono(noise)
	var e := d.estimate()
	assert_true(e["confidence"] < BeatDetector.CONFIDENT, "noise confidence %.2f" % e["confidence"])


func test_needs_enough_audio() -> void:
	var d := BeatDetector.new(RATE)
	d.push_mono(_track(120.0, 0.0, 2.0))
	assert_near(d.estimate()["bpm"], 0.0, 0.0001, "too short")
