class_name ChoreographyGenerator
extends RefCounted
## Builds a dance chart for ANY song from its tempo, length, difficulty and a seed.
##
## Deterministic: the same (bpm, offset, duration, difficulty, seed, start_beat) always gives
## the same chart, so two players dancing the same song get exactly the same moves. That
## is what makes battles and shared challenge codes fair.
##
## Musical structure: moves come in 4-move phrases. A new phrase is usually followed by its
## mirror image (left <-> right), and earlier phrases come back like a chorus, which is how
## pop choreography is usually built.

const DIFFICULTY_NAMES: Array[String] = ["Easy", "Normal", "Hard"]
## Normal time between two moves (seconds) per difficulty.
const BASE_GAP_SECONDS: Array[float] = [1.7, 0.85, 0.85]
## Hard adds double-time bursts in the middle of phrases, never faster than this.
const BURST_GAP_SECONDS := 0.45
## Absolute minimum time between two moves per difficulty.
const MIN_GAP_SECONDS: Array[float] = [1.7, 0.85, 0.45]
## Largest average joint-angle change allowed between consecutive poses per difficulty.
const MAX_STEP: Array[float] = [80.0, 115.0, 180.0]
const PHRASE_LENGTH := 4
const END_MARGIN := 2.5
const HOLD_BEATS := 2.0


static func generate(library: PoseLibrary, bpm: float, offset: float, duration: float,
		difficulty: int, chart_seed: int, start_beat: int, song_id := "", title := "") -> Choreography:
	var c := Choreography.new()
	c.song_id = song_id
	c.title = title
	c.bpm = clampf(bpm, 40.0, 300.0)
	c.offset = offset
	c.duration = duration
	c.difficulty = clampi(difficulty, 0, 2)
	c.chart_seed = chart_seed
	c.start_beat = start_beat
	var pool := library.ids_for_difficulty(c.difficulty)
	if pool.is_empty():
		return c

	var rng := RandomNumberGenerator.new()
	rng.seed = chart_seed * 7919 + c.difficulty * 104729 + 17
	var beat_len := c.beat_length()
	var spacing := spacing_beats(c.bpm, c.difficulty)
	var last_beat := floorf((duration - END_MARGIN - offset) / beat_len)

	var beat := float(start_beat)
	var prev := "ready"
	var used := {}
	var history: Array = []          # finished phrases (Array[String] each)
	var phrase: Array[String] = []
	var phrase_index := 0
	var pos := PHRASE_LENGTH          # forces a new phrase plan on the first move

	while beat <= last_beat:
		if pos >= PHRASE_LENGTH:
			if not phrase.is_empty():
				history.append(phrase)
			phrase = _plan_phrase(library, pool, prev, history, phrase_index, c.difficulty, rng, used)
			phrase_index += 1
			pos = 0
		var pose_id := phrase[pos]
		var hold := 0.0
		if c.difficulty >= 1 and pos == PHRASE_LENGTH - 1 and phrase_index % 2 == 0:
			hold = HOLD_BEATS
		if hold > 0.0 and c.time_of_beat(beat + hold) > duration - END_MARGIN:
			hold = 0.0
		c.moves.append({"beat": beat, "time": c.time_of_beat(beat), "pose": pose_id, "hold": hold})
		used[pose_id] = int(used.get(pose_id, 0)) + 1
		prev = pose_id
		var step := spacing
		if c.difficulty == 2 and (pos == 1 or pos == 2) and spacing * 0.5 * beat_len >= BURST_GAP_SECONDS:
			step = spacing * 0.5  # Double-time burst.
		beat += step + hold
		pos += 1
	return c


## Beats between moves: the smallest of 1, 2, 4, 8 that respects the base gap.
static func spacing_beats(bpm: float, difficulty: int) -> float:
	var beat_len := 60.0 / bpm
	for s: float in [1.0, 2.0, 4.0, 8.0]:
		if s * beat_len >= BASE_GAP_SECONDS[clampi(difficulty, 0, 2)]:
			return s
	return 8.0


## Default 16-bit seed for a song, so the same song gets the same chart everywhere.
static func default_seed(song_id: String, difficulty: int) -> int:
	return Fingerprint.fnv1a32(("%s#%d" % [song_id, difficulty]).to_utf8_buffer()) & 0xFFFF


static func mirror_of(library: PoseLibrary, id: String) -> String:
	var mirror: String = library.get_pose(id).get("mirror_of", "")
	return mirror if not mirror.is_empty() else id


static func _plan_phrase(library: PoseLibrary, pool: Array[String], prev: String, history: Array,
		phrase_index: int, difficulty: int, rng: RandomNumberGenerator, used: Dictionary) -> Array[String]:
	var max_step: float = MAX_STEP[difficulty]
	var kind := phrase_index % 4
	# Odd phrases mirror the previous phrase.
	if kind % 2 == 1 and not history.is_empty():
		var last: Array = history[history.size() - 1]
		var mirrored: Array[String] = []
		for id: Variant in last:
			mirrored.append(mirror_of(library, str(id)))
		if mirrored != last and library.distance(prev, mirrored[0]) <= max_step:
			return mirrored
	# Some phrases bring back an earlier phrase, like a chorus.
	if kind == 0 and history.size() >= 2 and rng.randf() < 0.45:
		var pick: Array = history[rng.randi_range(0, history.size() - 2)]
		if library.distance(prev, str(pick[0])) <= max_step:
			var again: Array[String] = []
			for id: Variant in pick:
				again.append(str(id))
			return again
	var out: Array[String] = []
	var last_id := prev
	for i in PHRASE_LENGTH:
		var next := _pick_next(library, pool, last_id, max_step, rng, used, out)
		out.append(next)
		last_id = next
	return out


static func _pick_next(library: PoseLibrary, pool: Array[String], prev: String, max_step: float,
		rng: RandomNumberGenerator, used: Dictionary, phrase: Array[String]) -> String:
	var candidates: Array[String] = []
	for id in pool:
		if id != prev and library.distance(prev, id) <= max_step:
			candidates.append(id)
	if candidates.is_empty():
		for id in pool:
			if id != prev:
				candidates.append(id)
	if candidates.is_empty():
		return pool[0]
	# Prefer poses that were used less, and avoid repeating within the phrase.
	var weights := PackedFloat32Array()
	var total := 0.0
	for id in candidates:
		var w := 1.0 / (1.0 + float(used.get(id, 0)))
		if phrase.has(id):
			w *= 0.2
		weights.append(w)
		total += w
	var r := rng.randf() * total
	for i in candidates.size():
		r -= weights[i]
		if r <= 0.0:
			return candidates[i]
	return candidates[candidates.size() - 1]
