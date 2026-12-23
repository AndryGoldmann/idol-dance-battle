class_name DanceFile
extends RefCounted
## Dance files (*.dance.json): a Dance Maker chart and/or its recorded bones, to share with friends
## or move between phone and PC. The music is NOT inside: every player adds their own song.
##
##   {"format": "idol-dance", "version": 1, "title": ...,
##    "chart": {Choreography.to_dict()}, "track": {BoneTrack.to_dict()}}
##
## tools/video_to_dance.py writes the same format, and tools/validate_bones.py checks it.

const FORMAT := "idol-dance"
const VERSION := 1
const EXTENSION := ".dance.json"
const MAX_BYTES := 40 * 1024 * 1024
const MAX_MOVES := 2000


static func export_text(chart: Choreography) -> String:
	var d := {"format": FORMAT, "version": VERSION, "title": chart.title, "chart": chart.to_dict()}
	if chart.track != null:
		d["track"] = chart.track.to_dict()
	return JSON.stringify(d)


static func file_name(title: String) -> String:
	var clean := title.validate_filename().strip_edges().replace(" ", "_").left(40)
	return (clean if not clean.is_empty() else "dance") + EXTENSION


## Reads a dance file: {"chart": Choreography or null, "track": BoneTrack or null}, or
## {"error": "..."}. Everything is checked, because files can come from anybody.
static func import_text(text: String, library: PoseLibrary) -> Dictionary:
	if text.length() > MAX_BYTES:
		return {"error": "That file is too big."}
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"error": I18n.t("That isn't a dance file (*%s).") % EXTENSION}
	var d: Dictionary = json.data
	if str(d.get("format", "")) != FORMAT:
		return {"error": I18n.t("That isn't a dance file (*%s).") % EXTENSION}
	if number(d.get("version"), 0.0, 0.0, 1000.0) > VERSION:
		return {"error": "This dance file needs a newer version of the game."}
	var track: BoneTrack = null
	if typeof(d.get("track")) == TYPE_DICTIONARY:
		track = BoneTrack.from_dict(d["track"])
	var chart: Choreography = null
	if typeof(d.get("chart")) == TYPE_DICTIONARY:
		chart = _read_chart(d["chart"], library)
	if track == null and (chart == null or chart.moves.is_empty()):
		return {"error": "There's no dance in that file."}
	return {"chart": chart, "track": track, "title": str(d.get("title", "")).left(80)}


## Puts an imported dance on the song that `target` belongs to. Moves sit on beats, so they follow
## that song's own tempo; without a known tempo the file's tempo is used.
static func apply(imported: Dictionary, target: Choreography, tempo_known: bool) -> void:
	var chart: Choreography = imported.get("chart")
	var track: BoneTrack = imported.get("track")
	var same_song := chart != null and chart.song_id == target.song_id
	if chart != null and (same_song or not tempo_known):
		target.bpm = chart.bpm
		target.offset = chart.offset
	elif track != null and track.bpm > 0.0 and not tempo_known:
		target.bpm = track.bpm
		target.offset = track.offset
	target.track = track
	target.moves.clear()
	target.custom_poses.clear()
	if chart != null and not chart.moves.is_empty():
		target.card_speed = chart.card_speed
		target.custom_poses.assign(chart.custom_poses)
		target.moves.assign(chart.moves)
		target.retime()
		if target.duration > 0.0:
			target.moves.assign(target.moves.filter(func(m: Dictionary) -> bool: return float(m["time"]) < target.duration))
	else:
		track.fill_chart(target, BoneTrack.comfortable_step(target.bpm))


static func _read_chart(d: Dictionary, library: PoseLibrary) -> Choreography:
	var c := Choreography.new()
	c.custom = true
	c.song_id = str(d.get("song_id", ""))
	c.title = str(d.get("title", ""))
	c.bpm = number(d.get("bpm"), 120.0, 20.0, 400.0)
	c.offset = number(d.get("offset"), 0.0, -60.0, 600.0)
	c.card_speed = number(d.get("card_speed"), 0.0, 0.0, MoveLane.MAX_SPEED)
	var renamed := {}   # Pose id in the file -> id in the game.
	var own := {}
	var poses: Variant = d.get("custom_poses")
	if typeof(poses) == TYPE_ARRAY:
		for p: Variant in poses:
			var pose := Choreography.parse_custom_pose(p)
			if pose.is_empty() or renamed.size() >= MAX_MOVES:
				continue
			# A file must never replace one of the game's own poses.
			var id := str(pose["id"])
			if not id.begins_with("my_") and not id.begins_with("trk_"):
				pose["id"] = "my_" + id
			if own.has(pose["id"]):
				continue
			renamed[id] = pose["id"]
			own[pose["id"]] = true
			c.custom_poses.append(pose)
	var moves: Variant = d.get("moves")
	if typeof(moves) == TYPE_ARRAY:
		for m: Variant in (moves as Array).slice(0, MAX_MOVES):
			if typeof(m) != TYPE_DICTIONARY:
				continue
			var id := str(m.get("pose", ""))
			id = renamed.get(id, id)
			var beat := number(m.get("beat"), -1.0, -1.0, 100000.0)
			if beat < 0.0 or (not own.has(id) and not library.has_pose(id)) or c.move_at_beat(beat) >= 0:
				continue
			c.moves.append({"beat": beat, "time": c.time_of_beat(beat), "pose": id,
				"hold": number(m.get("hold"), 0.0, 0.0, 64.0)})
	c.retime()
	return c


## A finite number from untrusted JSON, clamped; `fallback` if it isn't a number.
static func number(v: Variant, fallback: float, low: float, high: float) -> float:
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		return fallback
	var f := float(v)
	return clampf(f, low, high) if is_finite(f) else fallback
