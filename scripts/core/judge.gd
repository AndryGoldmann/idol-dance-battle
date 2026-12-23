class_name Judge
extends RefCounted
## Scores a dance run like a rhythm game: each move has a timing window around its beat.
## During the window the best pose match counts (weighted by timing), then a grade is given:
## PERFECT / GREAT / GOOD / MISS, with combo bonuses.

signal move_judged(index: int, grade: int, accuracy: float, points: int)
## The pose for a move just got better than before in its window (e.g. to grab a snapshot).
signal best_moment(index: int, value: float)

enum Grade { PERFECT, GREAT, GOOD, MISS }

const GRADE_NAMES: Array[String] = ["PERFECT", "GREAT", "GOOD", "MISS"]
const GRADE_POINTS: Array[int] = [1000, 700, 400, 0]
## Minimum accuracy for PERFECT, GREAT, GOOD.
const GRADE_THRESHOLDS: Array[float] = [0.82, 0.64, 0.42]
const EARLY_WINDOW := 0.5     ## Seconds before the beat when the pose starts counting.
const LATE_WINDOW := 0.3      ## Seconds after the beat (after the hold, for holds).
const SWEET_SPOT := 0.12      ## Within this many seconds of the beat, timing is perfect.
const MAX_COMBO_BONUS := 0.5  ## Up to +50% points on a long combo.
const COMBO_FOR_MAX_BONUS := 20

var chart: Choreography
var library: PoseLibrary
var leniency := 1.0
var roll_offset := 0.0

var score := 0
var combo := 0
var max_combo := 0
var counts: Array[int] = [0, 0, 0, 0]
var move_grades: Array[int] = []       ## -1 until judged.
var move_accuracy: Array[float] = []
var last_eval: Dictionary = {}          ## Last PoseMatcher result, for on-screen feedback.
var current_move := -1                  ## Move currently in its window (for the ghost/hints).

var _limb_sum := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])
var _limb_n := PackedInt32Array([0, 0, 0, 0, 0])
var _next := 0
var _active: Array[Dictionary] = []
var _last_frame_time := -1.0


func _init(p_chart: Choreography, p_library: PoseLibrary) -> void:
	chart = p_chart
	library = p_library
	for i in chart.moves.size():
		move_grades.append(-1)
		move_accuracy.append(0.0)


func window_start(index: int) -> float:
	return float(chart.moves[index]["time"]) - EARLY_WINDOW


func window_end(index: int) -> float:
	var m: Dictionary = chart.moves[index]
	return float(m["time"]) + chart.hold_seconds(m) + LATE_WINDOW


func is_finished() -> bool:
	return _next >= chart.moves.size() and _active.is_empty()


## Call every frame with the song time and the latest pose (may be null).
func update(song_time: float, frame: PoseFrame) -> void:
	while _next < chart.moves.size() and song_time >= window_start(_next):
		_active.append({"index": _next, "best": 0.0, "hold_sum": 0.0, "hold_n": 0})
		_next += 1
	var new_frame := frame != null and frame.timestamp != _last_frame_time
	if frame != null:
		_last_frame_time = frame.timestamp
	current_move = _guided_move(song_time)
	for entry in _active:
		var index: int = entry["index"]
		var m: Dictionary = chart.moves[index]
		var pose := library.get_pose(str(m["pose"]))
		var ev := PoseMatcher.evaluate(frame, pose, roll_offset, leniency)
		if index == current_move:
			last_eval = ev
		var hit_time: float = m["time"]
		var hold_end := hit_time + chart.hold_seconds(m)
		var s: float = ev["score"]
		if song_time <= hit_time or hold_end <= hit_time:
			_offer_best(entry, s * timing_factor(song_time - hit_time), ev)
		else:
			if song_time <= hold_end + SWEET_SPOT:
				_offer_best(entry, s, ev)  # Arriving a bit late is fine for a hold.
			if new_frame and song_time <= hold_end:
				entry["hold_sum"] += s
				entry["hold_n"] += 1
	var still_active: Array[Dictionary] = []
	for entry in _active:
		if song_time > window_end(entry["index"]):
			_finalize(entry)
		else:
			still_active.append(entry)
	_active = still_active


## The move the ghost and hints show. Windows overlap when moves are close together (Hard), so
## once a move's beat (or hold) is over, the next one takes its place. Scoring isn't affected.
func _guided_move(song_time: float) -> int:
	for entry in _active:
		var index: int = entry["index"]
		if song_time <= window_end(index) - LATE_WINDOW + SWEET_SPOT:
			return index
	return int(_active[0]["index"]) if not _active.is_empty() else -1


## Judge every remaining move (e.g. the song ended early).
func finish() -> void:
	for entry in _active:
		_finalize(entry)
	_active.clear()
	while _next < chart.moves.size():
		_finalize({"index": _next, "best": 0.0, "hold_sum": 0.0, "hold_n": 0})
		_next += 1


static func timing_factor(dt: float) -> float:
	var a := absf(dt)
	if a <= SWEET_SPOT:
		return 1.0
	var edge := EARLY_WINDOW if dt < 0.0 else LATE_WINDOW
	return lerpf(1.0, 0.8, clampf((a - SWEET_SPOT) / (edge - SWEET_SPOT), 0.0, 1.0))


static func grade_for(accuracy: float) -> int:
	for g in 3:
		if accuracy >= GRADE_THRESHOLDS[g]:
			return g
	return Grade.MISS


static func points_for(grade: int, combo_before: int) -> int:
	var bonus := MAX_COMBO_BONUS * minf(float(combo_before) / COMBO_FOR_MAX_BONUS, 1.0)
	return int(round(GRADE_POINTS[grade] * (1.0 + bonus)))


func _finalize(entry: Dictionary) -> void:
	var index: int = entry["index"]
	if move_grades[index] >= 0:
		return
	var accuracy: float = entry["best"]
	if int(entry["hold_n"]) > 0:
		accuracy = 0.5 * accuracy + 0.5 * float(entry["hold_sum"]) / float(entry["hold_n"])
	var grade := grade_for(accuracy)
	var points := points_for(grade, combo)
	if grade == Grade.MISS:
		combo = 0
	else:
		combo += 1
		max_combo = maxi(max_combo, combo)
	score += points
	counts[grade] += 1
	move_grades[index] = grade
	move_accuracy[index] = accuracy
	move_judged.emit(index, grade, accuracy, points)
	# Limb stats come from the judged (best) moment of each move, not the transitions.
	if entry.has("best_limbs"):
		_accumulate_limbs(entry["best_limbs"])
	elif grade == Grade.MISS:
		_accumulate_limbs(_scored_limbs_as_zero(index))


func _offer_best(entry: Dictionary, value: float, ev: Dictionary) -> void:
	if value > float(entry["best"]):
		entry["best"] = value
		entry["best_limbs"] = ev["limb_scores"]
		best_moment.emit(int(entry["index"]), value)


func _scored_limbs_as_zero(index: int) -> PackedFloat32Array:
	var out := PackedFloat32Array([-1.0, -1.0, -1.0, -1.0, -1.0])
	var pose := library.get_pose(str(chart.moves[index]["pose"]))
	if pose.is_empty():
		return out
	var mask: PackedByteArray = pose["mask"]
	for b in Body.BONE_COUNT:
		if mask[b] != 0:
			out[Body.BONE_LIMB[b]] = 0.0
	return out


func _accumulate_limbs(limb_scores: PackedFloat32Array) -> void:
	for l in Body.LIMB_COUNT:
		if limb_scores[l] >= 0.0:
			_limb_sum[l] += limb_scores[l]
			_limb_n[l] += 1


## Score if every move were PERFECT.
func max_score() -> int:
	var total := 0
	for i in chart.moves.size():
		total += points_for(Grade.PERFECT, i)
	return total


func score_ratio() -> float:
	var m := max_score()
	return float(score) / m if m > 0 else 0.0


static func letter_for(ratio: float) -> String:
	if ratio >= 0.9:
		return "S"
	if ratio >= 0.8:
		return "A"
	if ratio >= 0.65:
		return "B"
	if ratio >= 0.5:
		return "C"
	return "D"


## Average score per limb over the run (-1 if never scored).
func limb_averages() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for l in Body.LIMB_COUNT:
		out.append(_limb_sum[l] / _limb_n[l] if _limb_n[l] > 0 else -1.0)
	return out


func results() -> Dictionary:
	var limbs := limb_averages()
	var weakest := -1
	for l in Body.LIMB_COUNT:
		if limbs[l] >= 0.0 and (weakest < 0 or limbs[l] < limbs[weakest]):
			weakest = l
	var ratio := score_ratio()
	return {
		"score": score,
		"max_score": max_score(),
		"ratio": ratio,
		"letter": letter_for(ratio),
		"counts": counts.duplicate(),
		"max_combo": max_combo,
		"moves": chart.moves.size(),
		"limb_averages": limbs,
		"weakest_limb": weakest,
	}
