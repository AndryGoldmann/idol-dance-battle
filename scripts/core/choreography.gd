class_name Choreography
extends RefCounted
## A dance chart: which pose to hit on which beat. Like a step chart in arrow-dance games,
## but each "note" is a full-body pose.

const MIN_CAPTURED_BONES := 5  ## Torso plus at least 4 limb bones for a captured pose.

var song_id := ""
var title := ""
var bpm := 120.0
var offset := 0.0        ## Seconds: time of beat 0 in the song.
var duration := 0.0      ## Song length in seconds.
var difficulty := 1      ## 0 easy, 1 normal, 2 hard.
var chart_seed := 0
var start_beat := 8
var card_speed := 0.0    ## Pose-card speed multiplier chosen in Dance Maker (0 = use the setting).
var custom := false      ## Made in Dance Maker (not generated from a seed).
## Poses the player captured in Dance Maker: { "id", "name", "angles": PackedFloat32Array, "mask": PackedByteArray }
var custom_poses: Array[Dictionary] = []
var track: BoneTrack     ## The recorded dance the moves came from, if any (saved in its own file).
## Each move: { "beat": float, "time": float, "pose": String, "hold": float (beats, 0 = hit) }
var moves: Array[Dictionary] = []


func beat_length() -> float:
	return 60.0 / bpm


func time_of_beat(beat: float) -> float:
	return offset + beat * beat_length()


func beat_at(time: float) -> float:
	return (time - offset) / beat_length()


func hold_seconds(move: Dictionary) -> float:
	return float(move.get("hold", 0.0)) * beat_length()


func last_move_end() -> float:
	if moves.is_empty():
		return 0.0
	var m: Dictionary = moves[moves.size() - 1]
	return float(m["time"]) + hold_seconds(m)


## Index of the first move whose time is >= time (moves.size() if none).
func next_move_index(time: float) -> int:
	var lo := 0
	var hi := moves.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if float(moves[mid]["time"]) < time:
			lo = mid + 1
		else:
			hi = mid
	return lo


## Recomputes every move's time from its beat (after the BPM or offset changed) and sorts by time.
func retime() -> void:
	for m in moves:
		m["time"] = time_of_beat(float(m.get("beat", 0.0)))
	moves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["beat"]) < float(b["beat"]))


## Index of the move on this beat (within 1/100 beat), or -1.
func move_at_beat(beat: float) -> int:
	for i in moves.size():
		if absf(float(moves[i].get("beat", -999.0)) - beat) < 0.01:
			return i
	return -1


## Puts a pose on a beat, replacing any move already there.
func set_move(beat: float, pose_id: String) -> void:
	var i := move_at_beat(beat)
	if i >= 0:
		moves[i]["pose"] = pose_id
		return
	moves.append({"beat": beat, "time": time_of_beat(beat), "pose": pose_id, "hold": 0.0})
	retime()


func remove_move(beat: float) -> bool:
	var i := move_at_beat(beat)
	if i < 0:
		return false
	moves.remove_at(i)
	return true


func to_dict() -> Dictionary:
	var d := {
		"song_id": song_id, "title": title, "bpm": bpm, "offset": offset, "duration": duration,
		"difficulty": difficulty, "seed": chart_seed, "start_beat": start_beat, "moves": moves.duplicate(true),
	}
	if custom:
		d["custom"] = true
		d["card_speed"] = card_speed
		var poses: Array = []
		for p in custom_poses:
			poses.append({"id": p["id"], "name": p["name"], "angles": Array(p["angles"]), "mask": Array(p["mask"])})
		d["custom_poses"] = poses
	return d


static func from_dict(d: Dictionary) -> Choreography:
	var c := Choreography.new()
	c.song_id = str(d.get("song_id", ""))
	c.title = str(d.get("title", ""))
	c.bpm = float(d.get("bpm", 120.0))
	c.offset = float(d.get("offset", 0.0))
	c.duration = float(d.get("duration", 0.0))
	c.difficulty = int(d.get("difficulty", 1))
	c.chart_seed = int(d.get("seed", 0))
	c.start_beat = int(d.get("start_beat", 8))
	c.custom = bool(d.get("custom", false))
	c.card_speed = float(d.get("card_speed", 0.0))
	var poses: Array = d.get("custom_poses", [])
	for p: Variant in poses:
		var pose := parse_custom_pose(p)
		if not pose.is_empty():
			c.custom_poses.append(pose)
	var list: Array = d.get("moves", [])
	for m: Variant in list:
		if typeof(m) == TYPE_DICTIONARY:
			var move: Dictionary = m
			if not move.has("time"):
				move["time"] = c.time_of_beat(float(move.get("beat", 0.0)))
			c.moves.append(move)
	return c


## A captured pose from JSON, or {} if it is malformed.
static func parse_custom_pose(p: Variant) -> Dictionary:
	if typeof(p) != TYPE_DICTIONARY:
		return {}
	var raw_angles: Variant = p.get("angles")
	var raw_mask: Variant = p.get("mask")
	var id := str(p.get("id", ""))
	if id.is_empty() or typeof(raw_angles) != TYPE_ARRAY or typeof(raw_mask) != TYPE_ARRAY \
			or raw_angles.size() != Body.BONE_COUNT or raw_mask.size() != Body.BONE_COUNT:
		return {}
	var angles := Body.standing_angles()
	var mask := PackedByteArray()
	mask.resize(Body.BONE_COUNT)
	for b in Body.BONE_COUNT:
		var a := DanceFile.number(raw_angles[b], INF, -3600.0, 3600.0)
		if is_finite(a) and DanceFile.number(raw_mask[b], 0.0, 0.0, 1.0) >= 0.5:
			mask[b] = 1
		if is_finite(a):
			angles[b] = fposmod(a, 360.0)
	if mask.count(1) == 0:
		return {}
	return {"id": id, "name": str(p.get("name", "My move")).left(40), "hint": "Your own move", "tier": 0,
		"angles": angles, "mask": mask, "mirror_of": ""}


## A pose from bone angles measured on the camera (NAN = bone not seen, so not scored).
## Returns {} unless the torso and at least MIN_CAPTURED_BONES bones were seen.
static func make_custom_pose(angles: PackedFloat32Array, id: String, pose_name: String) -> Dictionary:
	if angles.size() != Body.BONE_COUNT or is_nan(angles[Body.Bone.TORSO]):
		return {}
	var out := Body.standing_angles()
	var mask := PackedByteArray()
	mask.resize(Body.BONE_COUNT)
	for b in Body.BONE_COUNT:
		if not is_nan(angles[b]):
			out[b] = fposmod(angles[b], 360.0)
			mask[b] = 1
	if mask.count(1) < MIN_CAPTURED_BONES:
		return {}
	return {"id": id, "name": pose_name, "hint": "Your own move", "tier": 0, "angles": out, "mask": mask, "mirror_of": ""}


## Tempo from beat taps (song seconds): {"bpm", "offset"}, or {} if the taps aren't steady.
static func tempo_from_taps(taps: Array[float]) -> Dictionary:
	if taps.size() < 4:
		return {}
	var gaps: Array[float] = []
	for i in range(1, taps.size()):
		gaps.append(taps[i] - taps[i - 1])
	gaps.sort()
	var gap := gaps[gaps.size() >> 1]
	if gap < 0.25 or gap > 2.0:  # 30 - 240 BPM
		return {}
	# Least-squares fit of tap time against beat number: early and late taps cancel out.
	var n_mean := 0.0
	var t_mean := 0.0
	var beats: Array[float] = []
	var n := 0.0
	for i in taps.size():
		# Count beats gap by gap, so a skipped beat still counts as two.
		if i > 0:
			n += maxf(roundf((taps[i] - taps[i - 1]) / gap), 1.0)
		beats.append(n)
		n_mean += n
		t_mean += taps[i]
	n_mean /= taps.size()
	t_mean /= taps.size()
	var cov := 0.0
	var var_n := 0.0
	for i in taps.size():
		cov += (beats[i] - n_mean) * (taps[i] - t_mean)
		var_n += (beats[i] - n_mean) * (beats[i] - n_mean)
	if var_n > 0.0 and cov > 0.0:
		gap = cov / var_n
	var bpm := snappedf(60.0 / gap, 0.5)
	var beat := 60.0 / bpm
	# Average phase of the taps on a circle, so taps a little early or late both count.
	var sum := Vector2.ZERO
	for t in taps:
		sum += Vector2.from_angle(fposmod(t, beat) / beat * TAU)
	var offset := fposmod(sum.angle() / TAU * beat, beat)
	return {"bpm": bpm, "offset": snappedf(offset, 0.001)}
