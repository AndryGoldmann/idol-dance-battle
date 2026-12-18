extends TestCase

const INFO := {"difficulty": 2, "fingerprint": 0xDEADBEEF, "bpm": 128.5, "offset": 0.337,
	"duration": 201.4, "seed": 51234, "start_beat": 24, "score": 87650}


func test_roundtrip() -> void:
	var code := ChallengeCode.encode(INFO)
	assert_true(code.begins_with("IDB-"), code)
	var d := ChallengeCode.decode(code)
	assert_true(d["ok"], "decoded: %s" % d.get("error", ""))
	assert_eq(d["difficulty"], 2)
	assert_eq(d["fingerprint"], 0xDEADBEEF)
	assert_near(d["bpm"], 128.5, 0.001)
	assert_near(d["offset"], 0.337, 0.0005)
	assert_near(d["duration"], 202.0, 0.001, "duration rounded up")
	assert_eq(d["seed"], 51234)
	assert_eq(d["start_beat"], 24)
	assert_eq(d["score"], 87650)


func test_forgiving_input() -> void:
	var code := ChallengeCode.encode(INFO)
	var messy := " " + code.to_lower().replace("-", " ").replace("0", "o").replace("1", "l") + " "
	assert_true(ChallengeCode.decode(messy)["ok"], "lowercase / O / l / spaces accepted")


func test_typo_detected() -> void:
	var code := ChallengeCode.encode(INFO)
	var chars := code.split("")
	var i := code.length() - 3
	chars[i] = "7" if chars[i] != "7" else "8"
	assert_true(not ChallengeCode.decode("".join(chars))["ok"], "typo rejected")
	assert_true(not ChallengeCode.decode("IDB-1234")["ok"], "short code rejected")
	assert_true(not ChallengeCode.decode("hello world")["ok"], "garbage rejected")
