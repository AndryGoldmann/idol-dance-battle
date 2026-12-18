class_name Choreography
extends RefCounted
## A dance chart: which pose to hit on which beat. Like a step chart in arrow-dance games,
## but each "note" is a full-body pose.

var song_id := ""
var title := ""
var bpm := 120.0
var offset := 0.0        ## Seconds: time of beat 0 in the song.
var duration := 0.0      ## Song length in seconds.
var difficulty := 1      ## 0 easy, 1 normal, 2 hard.
var chart_seed := 0
var start_beat := 8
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


func to_dict() -> Dictionary:
	return {
		"song_id": song_id, "title": title, "bpm": bpm, "offset": offset, "duration": duration,
		"difficulty": difficulty, "seed": chart_seed, "start_beat": start_beat, "moves": moves.duplicate(true),
	}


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
	var list: Array = d.get("moves", [])
	for m: Variant in list:
		if typeof(m) == TYPE_DICTIONARY:
			var move: Dictionary = m
			if not move.has("time"):
				move["time"] = c.time_of_beat(float(move.get("beat", 0.0)))
			c.moves.append(move)
	return c
