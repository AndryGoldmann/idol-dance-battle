class_name BoneTrack
extends RefCounted
## A whole recorded dance: body poses over time, from the camera, a video or an imported file.
## Dance Maker turns it into pose cards on the beats of any song.
##
## `data` is the pose packets one after another (Body.PACKET_SIZE floats per frame, first float =
## seconds from the start of the music), in the same mirror view as the live camera.

const FPS := 15.0                  ## Frames per second that recordings and videos are stored at.
const MAX_FRAMES := 15000          ## ~16 minutes at 15 fps.
const MAX_GAP := 0.5               ## Longest gap (seconds) that is filled between two frames.
const MAX_SWAP_SECONDS := 0.6      ## Left/right mix-ups longer than this are taken for a real turn.
const SAME_POSE_DEGREES := 12.0    ## Poses closer than this (mean bone angle) share one card.
const MIN_MOVE_SECONDS := 0.85     ## Time a player needs between two poses.

var title := ""
var song_id := ""                  ## Song the dance was recorded to ("" = unknown).
var bpm := 0.0                     ## Tempo of that song (0 = unknown).
var offset := 0.0                  ## Second of beat 0 in that song.
var source := ""                   ## "camera", "video" or "file".
var data := PackedFloat32Array()


func frame_count() -> int:
	return data.size() / Body.PACKET_SIZE


func time_of(i: int) -> float:
	return data[i * Body.PACKET_SIZE]


func start_time() -> float:
	return time_of(0) if frame_count() > 0 else 0.0


func end_time() -> float:
	return time_of(frame_count() - 1) if frame_count() > 0 else 0.0


func frame(i: int) -> PoseFrame:
	return PoseFrame.from_packet(data.slice(i * Body.PACKET_SIZE, (i + 1) * Body.PACKET_SIZE))


## Adds a frame. Ignored when it's malformed, not newer than the last one, or the track is full.
func append(f: PoseFrame, time: float) -> bool:
	if f == null or not is_finite(time) or frame_count() >= MAX_FRAMES:
		return false
	if frame_count() > 0 and time <= end_time():
		return false
	var packet := f.to_packet()
	packet[0] = time
	data.append_array(packet)
	return true


## Builds a track from raw packets (Android plugin, files): broken frames are skipped, broken
## joints hidden, and tracking glitches cleaned up.
static func from_packets(packets: PackedFloat32Array) -> BoneTrack:
	var t := BoneTrack.new()
	for i in packets.size() / Body.PACKET_SIZE:
		var f := PoseFrame.from_packet(packets.slice(i * Body.PACKET_SIZE, (i + 1) * Body.PACKET_SIZE))
		if f != null:
			t.append(f, f.timestamp)
	t.clean()
	return t


## Body pose at a time (seconds), blended between frames, or null where nobody was tracked.
func frame_at(time: float) -> PoseFrame:
	var n := frame_count()
	if n == 0 or time < start_time() - MAX_GAP * 0.5 or time > end_time() + MAX_GAP * 0.5:
		return null
	var lo := 0
	var hi := n - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if time_of(mid) <= time:
			lo = mid
		else:
			hi = mid - 1
	var a := frame(lo)
	if lo + 1 >= n or time <= a.timestamp:
		return a
	var b := frame(lo + 1)
	var gap := b.timestamp - a.timestamp
	if gap > MAX_GAP:
		if time - a.timestamp > MAX_GAP * 0.5 and b.timestamp - time > MAX_GAP * 0.5:
			return null
		return a if time - a.timestamp <= b.timestamp - time else b
	var w := (time - a.timestamp) / gap
	var out := a.copy()
	out.timestamp = time
	for j in Body.JOINT_COUNT:
		# Never blend with a joint nobody saw: its position is only a guess.
		if b.visibility[j] < PoseSmoother.TRACKED:
			continue
		if a.visibility[j] < PoseSmoother.TRACKED:
			out.points[j] = b.points[j]
			out.visibility[j] = b.visibility[j]
			continue
		out.points[j] = a.points[j].lerp(b.points[j], w)
		out.visibility[j] = lerpf(a.visibility[j], b.visibility[j], w)
	return out


# --- Cleaning ----------------------------------------------------------------

## Repairs typical tracking glitches: left/right mix-ups and single joints that jump away for one
## frame and come back.
func clean() -> void:
	_fix_side_swaps()
	_remove_spikes()


static func swap_sides(f: PoseFrame) -> void:
	for l in range(0, Body.JOINT_COUNT, 2):  # Joints are ordered left, right, left, right...
		var p := f.points[l]
		f.points[l] = f.points[l + 1]
		f.points[l + 1] = p
		var v := f.visibility[l]
		f.visibility[l] = f.visibility[l + 1]
		f.visibility[l + 1] = v


## True when the body in b fits a much better with its left and right swapped.
static func _sides_flipped(a: PoseFrame, b: PoseFrame) -> bool:
	var kept := 0.0
	var swapped := 0.0
	var width := 0.0
	for l: int in [Body.Joint.L_SHOULDER, Body.Joint.L_HIP]:
		for f in [a, b]:
			if f.visibility[l] < PoseSmoother.TRACKED or f.visibility[l + 1] < PoseSmoother.TRACKED:
				return false
		kept += a.points[l].distance_to(b.points[l]) + a.points[l + 1].distance_to(b.points[l + 1])
		swapped += a.points[l].distance_to(b.points[l + 1]) + a.points[l + 1].distance_to(b.points[l])
		width += a.points[l].distance_to(a.points[l + 1])
	return kept > width and swapped < kept * 0.4


func _fix_side_swaps() -> void:
	var n := frame_count()
	var flips: Array[int] = []   # Frames where left and right suddenly trade places.
	var prev: PoseFrame = frame(0) if n > 0 else null
	for i in range(1, n):
		var f := frame(i)
		if f.timestamp - prev.timestamp < 0.25 and _sides_flipped(prev, f):
			flips.append(i)
		prev = f
	var k := 0
	while k + 1 < flips.size():
		# There and back again within a moment: the model mixed the sides up in between.
		if time_of(flips[k + 1]) - time_of(flips[k]) <= MAX_SWAP_SECONDS:
			for i in range(flips[k], flips[k + 1]):
				var f := frame(i)
				swap_sides(f)
				_store(i, f)
			k += 2
		else:
			k += 1


func _remove_spikes() -> void:
	var n := frame_count()
	if n < 3:
		return
	var a := frame(0)
	var b := frame(1)
	for i in range(1, n - 1):
		var c := frame(i + 1)
		var changed := false
		var torso := maxf(a.torso_length(), 0.05)
		if c.timestamp - a.timestamp < 0.3:
			for j in Body.JOINT_COUNT:
				if a.visibility[j] < PoseSmoother.TRACKED or c.visibility[j] < PoseSmoother.TRACKED:
					continue
				var middle := (a.points[j] + c.points[j]) * 0.5
				if a.points[j].distance_to(c.points[j]) < torso * 0.35 and b.points[j].distance_to(middle) > torso * 0.8:
					b.points[j] = middle
					changed = true
		if changed:
			_store(i, b)
		a = b
		b = c


func _store(i: int, f: PoseFrame) -> void:
	var packet := f.to_packet()
	for k in Body.PACKET_SIZE:
		data[i * Body.PACKET_SIZE + k] = packet[k]


## The same dance with left and right swapped (for videos that were already mirrored).
func mirror() -> void:
	for i in frame_count():
		var f := frame(i)
		swap_sides(f)
		for j in Body.JOINT_COUNT:
			f.points[j].x = f.aspect - f.points[j].x
		_store(i, f)


# --- Using a dance on a song -------------------------------------------------

## Where in the recording to look for a moment of the song. The same song plays 1:1; on another
## song the dance follows the beat, so it speeds up or slows down with the music.
func track_time(chart: Choreography, song_time: float) -> float:
	if bpm <= 0.0 or song_id.is_empty() or song_id == chart.song_id:
		return song_time
	return offset + chart.beat_at(song_time) * 60.0 / bpm


func frame_for_song(chart: Choreography, song_time: float) -> PoseFrame:
	return frame_at(track_time(chart, song_time))


## Beats between two poses that leave enough time to move: 1, 2, 4 or 8.
static func comfortable_step(song_bpm: float) -> float:
	var step := 1.0
	while step < 8.0 and step * 60.0 / maxf(song_bpm, 1.0) < MIN_MOVE_SECONDS:
		step *= 2.0
	return step


## Replaces the chart's moves with poses taken from this dance, one every `step` beats.
## Repeated poses share a card, and a pose that is simply held isn't asked for again.
## Returns the number of moves.
func fill_chart(chart: Choreography, step: float) -> int:
	chart.moves.clear()
	chart.custom_poses = chart.custom_poses.filter(func(p: Dictionary) -> bool: return not str(p["id"]).begins_with("trk_"))
	var made: Array[Dictionary] = []
	var last_id := ""
	var last_beat := -100.0
	var beat := maxf(0.0, ceilf(chart.beat_at(0.0) / step) * step)
	var end_beat := chart.beat_at(chart.duration) if chart.duration > 0.0 else 100000.0
	var track_end := end_time()
	while beat <= end_beat:
		var t := chart.time_of_beat(beat)
		if track_time(chart, t) > track_end:
			break
		var f := frame_for_song(chart, t)
		var id := "trk_%08x_%d" % [Fingerprint.of_string(chart.song_id), made.size() + 1]
		var pose := {} if f == null else Choreography.make_custom_pose(f.bone_angles(), id, "Move %d" % (made.size() + 1))
		if not pose.is_empty():
			var same := _find_same(made, pose)
			if same.is_empty():
				made.append(pose)
			else:
				pose = same
			if str(pose["id"]) != last_id or beat - last_beat >= 8.0:
				last_id = pose["id"]
				last_beat = beat
				chart.moves.append({"beat": beat, "time": t, "pose": last_id, "hold": 0.0})
		beat += step
	chart.custom_poses.append_array(made)
	return chart.moves.size()


static func _find_same(poses: Array[Dictionary], pose: Dictionary) -> Dictionary:
	for p in poses:
		if p["mask"] != pose["mask"]:
			continue
		var total := 0.0
		var worst := 0.0
		var n := 0
		for b in Body.BONE_COUNT:
			if p["mask"][b] == 1:
				var d := absf(Body.angle_diff(p["angles"][b], pose["angles"][b]))
				total += d
				worst = maxf(worst, d * Body.BONE_WEIGHT[b])
				n += 1
		if n > 0 and total / n <= SAME_POSE_DEGREES and worst <= SAME_POSE_DEGREES * 2.5:
			return p
	return {}


# --- Files ---------------------------------------------------------------------

func to_dict() -> Dictionary:
	var frames: Array = []
	for i in frame_count():
		var row: Array = [snappedf(time_of(i), 0.001), snappedf(data[i * Body.PACKET_SIZE + 1], 0.0001)]
		for j in Body.JOINT_COUNT:
			var base := i * Body.PACKET_SIZE + Body.PACKET_HEADER + j * 3
			row.append(snappedf(data[base], 0.0001))
			row.append(snappedf(data[base + 1], 0.0001))
			row.append(snappedf(data[base + 2], 0.01))
		frames.append(row)
	return {"title": title, "song_id": song_id, "bpm": bpm, "offset": offset, "source": source,
		"joints": Body.Joint.keys(), "frames": frames}


## A track from JSON, or null if there's no usable frame in it.
static func from_dict(d: Dictionary) -> BoneTrack:
	var rows: Variant = d.get("frames")
	if typeof(rows) != TYPE_ARRAY:
		return null
	var packets := PackedFloat32Array()
	for row: Variant in (rows as Array).slice(0, MAX_FRAMES):
		if typeof(row) != TYPE_ARRAY or row.size() != Body.PACKET_SIZE:
			continue
		for v: Variant in row:
			packets.append(float(v) if typeof(v) in [TYPE_FLOAT, TYPE_INT] else NAN)
	var t := from_packets(packets)
	if t.frame_count() < 2:
		return null
	t.title = str(d.get("title", ""))
	t.song_id = str(d.get("song_id", ""))
	t.bpm = DanceFile.number(d.get("bpm"), 0.0, 0.0, 400.0)
	t.offset = DanceFile.number(d.get("offset"), 0.0, -60.0, 600.0)
	t.source = str(d.get("source", "file"))
	return t
