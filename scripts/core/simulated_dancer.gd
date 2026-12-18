class_name SimulatedDancer
extends RefCounted
## A virtual dancer that follows a chart with human-like timing, wobble and mistakes.
## Used for the CPU rival, the menu "attract" dancer, demo mode (no camera) and smoke tests.

var library: PoseLibrary
var chart: Choreography          ## null = free-style groove at 120 BPM.
var skill := 0.85                ## 0 = beginner, 1 = flawless.
var aspect := 0.75               ## Simulated camera image aspect (portrait 3:4).
var origin := Vector2(0.375, 0.56)
var unit := 0.2                  ## Torso length in image heights.

var _angles := PackedFloat32Array()
var _dancer_seed := 1
var _groove_ids: Array[String] = []
var _plan_cache := {}

const MAX_TIMING_ERROR := 0.45   ## Seconds; a dancer is never further off the beat than this.


func _init(p_library: PoseLibrary, p_chart: Choreography = null, p_skill := 0.85, dancer_seed := 1) -> void:
	library = p_library
	chart = p_chart
	skill = clampf(p_skill, 0.0, 1.0)
	_dancer_seed = dancer_seed
	_angles = Body.standing_angles()
	_groove_ids = library.ids_for_difficulty(1)


## Follow a new chart (or the same chart with a different skill/seed) from the start.
func setup(p_chart: Choreography, p_skill: float, dancer_seed: int) -> void:
	chart = p_chart
	skill = clampf(p_skill, 0.0, 1.0)
	_dancer_seed = dancer_seed
	_plan_cache.clear()


## Pose the dancer is aiming for at song time t.
func target_angles(t: float) -> PackedFloat32Array:
	if chart == null or chart.moves.is_empty():
		return _groove(t)
	# Skilled dancers start moving earlier so they land the pose on the beat; everyone
	# else is a little early or late on each move (more so at low skill).
	var anticipation := lerpf(0.0, 0.28, skill)
	var idx := chart.next_move_index(t + anticipation + MAX_TIMING_ERROR) - 1
	while idx >= 0 and t + anticipation < float(chart.moves[idx]["time"]) + float(_plan_for(idx)["delay"]):
		idx -= 1
	# A dancer who blanks on a move keeps doing the previous one.
	while idx >= 0 and bool(_plan_for(idx)["skip"]):
		idx -= 1
	if idx < 0:
		return _pose_angles("ready")
	var m: Dictionary = chart.moves[idx]
	var angles := _pose_angles(str(m["pose"]))
	var mistake: Dictionary = _plan_for(idx)["mistake"]
	for b: Variant in mistake:
		angles[int(b)] = fposmod(angles[int(b)] + float(mistake[b]), 360.0)
	return angles


func update(t: float, dt: float) -> PoseFrame:
	var target := target_angles(t)
	var rate := lerpf(5.0, 16.0, skill)
	var w := 1.0 - exp(-rate * maxf(dt, 0.0))
	for b in Body.BONE_COUNT:
		_angles[b] = rad_to_deg(lerp_angle(deg_to_rad(_angles[b]), deg_to_rad(target[b]), w))
	var shown := _angles.duplicate()
	var wobble := lerpf(22.0, 3.0, skill)
	for b in Body.BONE_COUNT:
		shown[b] = fposmod(shown[b] + wobble * sin(t * (1.3 + b * 0.37) + b * 1.7 + _dancer_seed), 360.0)
	var bpm := chart.bpm if chart != null else 120.0
	var beat_phase := fposmod(t * bpm / 60.0, 1.0)
	var bounce := Vector2(0.0, 0.012 * absf(sin(beat_phase * PI)))
	return PoseFrame.from_angles(shown, origin + bounce, unit, t, aspect)


func _pose_angles(id: String) -> PackedFloat32Array:
	var pose := library.get_pose(id)
	if pose.is_empty():
		return Body.standing_angles()
	var angles: PackedFloat32Array = pose["angles"]
	return angles.duplicate()


func _groove(t: float) -> PackedFloat32Array:
	if _groove_ids.is_empty():
		return Body.standing_angles()
	var step := int(floor(t * 2.0 / 2.0))  # 120 BPM, a new pose every 2 beats
	var id := _groove_ids[(step * 7 + _dancer_seed) % _groove_ids.size()]
	return _pose_angles(id)


## How this dancer will perform move `index`: timing error, a wrong limb, or a blank.
## Lower skill = more and bigger errors. Deterministic per dancer seed and move.
func _plan_for(index: int) -> Dictionary:
	if _plan_cache.has(index):
		return _plan_cache[index]
	var rng := RandomNumberGenerator.new()
	rng.seed = _dancer_seed * 1000003 + index * 7919
	var clumsy := 1.0 - skill
	var plan := {
		"delay": clampf(rng.randfn(0.1 * clumsy, 0.03 + 0.2 * clumsy), -MAX_TIMING_ERROR, MAX_TIMING_ERROR),
		"skip": index > 0 and rng.randf() < 0.12 * clumsy,
		"mistake": {},
	}
	var scored: Array[int] = []
	var pose := library.get_pose(str(chart.moves[index]["pose"]))
	if not pose.is_empty():
		var mask: PackedByteArray = pose["mask"]
		for b in Body.BONE_COUNT:
			if mask[b] != 0 and b != Body.Bone.TORSO:
				scored.append(b)
	var wrong_limbs := 0
	if rng.randf() < 0.9 * clumsy:
		wrong_limbs = 2 if rng.randf() < clumsy else 1
	for i in mini(wrong_limbs, scored.size()):
		var bone: int = scored[rng.randi_range(0, scored.size() - 1)]
		plan["mistake"][bone] = rng.randf_range(35.0, 90.0) * (1.0 if rng.randf() < 0.5 else -1.0)
	_plan_cache[index] = plan
	return plan
