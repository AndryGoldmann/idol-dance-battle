## Pushes body-tracking data through the game's REAL tracking code (packet -> PoseFrame ->
## PoseSmoother -> SkeletonView / PoseMatcher), exactly as the Android plugin delivers it, and
## looks for bone glitches: vanished or exploding skeletons, limbs flying across the screen,
## swapped left/right, poses that can't score 100%.
##
## Run by tools/validate_bones.py --godot PATH (check B010), or by hand:
##     godot --headless --path . -s res://tools/bone_check.gd
## Prints "BONE_CHECK_FAIL <scenario> <reason>" per problem and "BONE_CHECK_DONE" at the end.
extends SceneTree

const VIEW := Vector2(720, 1560)       ## Logical size of the game on a 1080x2340 phone.
const DT := 1.0 / 30.0
const ORIGIN := Vector2(0.375, 0.55)
const UNIT := 0.17                     ## Torso length as a fraction of the image height.
const DRAWN := 0.3                     ## SkeletonDrawer's visibility limit.
const MAX_STEP := 0.12                 ## Largest believable joint move in one 1/30 s frame (image heights).

var _failures := 0
var _scenarios := 0
var _reported := {}
var _scenario := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for m: String in ["_packet_round_trip", "_every_pose_scores_full", "_mirror_view", "_clean_dance",
			"_camera_jitter", "_corrupt_packet", "_nobody_in_view", "_hidden_limb_returns",
			"_camera_switch", "_uneven_frame_rate", "_collapsed_body"]:
		_scenario = m.trim_prefix("_")
		_scenarios += 1
		call(m)
	print("BONE_CHECK_DONE scenarios=%d failures=%d" % [_scenarios, _failures])
	quit(1 if _failures > 0 else 0)


## Reports each kind of problem once per scenario.
func _fail(msg: String) -> void:
	var digits := RegEx.create_from_string("[0-9.]+")
	var key := _scenario + digits.sub(msg, "#", true)
	if _reported.has(key):
		return
	_reported[key] = true
	_failures += 1
	print("BONE_CHECK_FAIL %s %s" % [_scenario, msg])


func _packet(angles: PackedFloat32Array, t: float, aspect := 0.75) -> PackedFloat32Array:
	return PoseFrame.from_angles(angles, ORIGIN, UNIT, t, aspect).to_packet()


func _raised_arms() -> PackedFloat32Array:
	var a := Body.standing_angles()
	a[Body.Bone.L_UPPER_ARM] = 270.0
	a[Body.Bone.L_FOREARM] = 300.0
	return a


func _finite(points: PackedVector2Array) -> bool:
	for p in points:
		if not p.is_finite():
			return false
	return true


## The frame must be drawable in both view modes without leaving the screen by a mile.
func _check_view(f: PoseFrame) -> void:
	for fit: int in [SkeletonView.Fit.CAMERA, SkeletonView.Fit.CENTER]:
		var view := SkeletonView.new()
		view.size = VIEW
		view.fit = fit as SkeletonView.Fit
		var pts := view._map_points(f)
		view.free()
		if not _finite(pts):
			_fail("skeleton has non-finite points (fit %d)" % fit)
			continue
		for j in Body.JOINT_COUNT:
			if f.visibility[j] >= DRAWN and not Rect2(Vector2.ZERO, VIEW).grow(VIEW.y).has_point(pts[j]):
				_fail("skeleton explodes off screen (fit %d, joint %d at %s)" % [fit, j, pts[j]])


## No drawn joint may move further between two frames than a body can.
func _check_step(before: PoseFrame, after: PoseFrame, limit := MAX_STEP) -> void:
	for j in Body.JOINT_COUNT:
		if before.visibility[j] >= DRAWN and after.visibility[j] >= DRAWN:
			var step := before.points[j].distance_to(after.points[j])
			if step > limit:
				_fail("joint %d jumps %.2f of the picture height in one frame" % [j, step])


func _packet_round_trip() -> void:
	for aspect: float in [0.75, 0.5625, 4.0 / 3.0]:
		var angles := _raised_arms()
		var f := PoseFrame.from_packet(_packet(angles, 0.0, aspect))
		var got := f.bone_angles()
		for b in Body.BONE_COUNT:
			if absf(Body.angle_diff(got[b], angles[b])) > 0.5:
				_fail("%s turns from %.1f to %.1f degrees (aspect %.2f)" % [Body.BONE_KEYS[b], angles[b], got[b], aspect])


func _every_pose_scores_full() -> void:
	var lib := PoseLibrary.load_default()
	for id in lib.order:
		var pose := lib.get_pose(id)
		var f := PoseFrame.from_packet(_packet(pose["angles"], 0.0))
		var score := float(PoseMatcher.evaluate(f, pose)["score"])
		if score < 0.99:
			_fail("pose '%s' danced perfectly only scores %.2f" % [id, score])
		_check_view(f)


func _mirror_view() -> void:
	var f := PoseFrame.from_packet(_packet(_raised_arms(), 0.0))
	if f.points[Body.Joint.L_WRIST].x >= f.mid_hip().x:
		_fail("the player's left arm is drawn on the right: the picture and the skeleton don't match")
	var angles := _raised_arms()
	var back := Body.mirror_angles(Body.mirror_angles(angles))
	for b in Body.BONE_COUNT:
		if absf(Body.angle_diff(back[b], angles[b])) > 0.01:
			_fail("mirroring twice changes %s" % Body.BONE_KEYS[b])


func _clean_dance() -> void:
	var lib := PoseLibrary.load_default()
	var chart := ChoreographyGenerator.generate(lib, 128.0, 0.0, 30.0, 2, 7, 8, "check", "check")
	var dancer := SimulatedDancer.new(lib, chart, 1.0, 3)
	var smoother := PoseSmoother.new()
	var prev: PoseFrame
	for i in int(20.0 / DT):
		var raw := dancer.update(i * DT, DT)
		var f := smoother.filter(PoseFrame.from_packet(raw.to_packet()))
		_check_view(f)
		if prev != null:
			_check_step(prev, f)
		prev = f


func _camera_jitter() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var smoother := PoseSmoother.new()
	var clean := PoseFrame.from_packet(_packet(_raised_arms(), 0.0))
	var raw_error := 0.0
	var smooth_error := 0.0
	for i in 150:
		var raw := clean.copy()
		raw.timestamp = i * DT
		for j in Body.JOINT_COUNT:
			raw.points[j] += Vector2(rng.randfn(0.0, 0.004), rng.randfn(0.0, 0.004))
		var f := smoother.filter(raw)
		if i > 30:
			for j in Body.JOINT_COUNT:
				raw_error += raw.points[j].distance_to(clean.points[j])
				smooth_error += f.points[j].distance_to(clean.points[j])
	if smooth_error > raw_error * 0.7:
		_fail("bones shake while standing still: the filter only removes %d%% of the camera noise" % int(100.0 * (1.0 - smooth_error / raw_error)))


func _corrupt_packet() -> void:
	for bad: float in [NAN, INF, -INF, 1.0e30]:
		var smoother := PoseSmoother.new()
		var prev: PoseFrame
		for i in 20:
			var packet := _packet(_raised_arms(), i * DT)
			if i == 8:
				for k in range(Body.PACKET_HEADER, packet.size()):
					packet[k] = bad
			elif i == 10:
				packet[Body.PACKET_HEADER + Body.Joint.L_WRIST * 3] = bad
			elif i == 12:
				packet[1] = bad
			var raw := PoseFrame.from_packet(packet)
			if raw == null:
				continue  # Rejected: the game keeps the previous skeleton.
			raw.timestamp = i * DT
			var f := smoother.filter(raw)
			_check_view(f)
			if not _finite(f.points):
				_fail("one corrupt reading (%s) breaks the skeleton for good" % str(bad))
				break
			if prev != null:
				_check_step(prev, f)
			prev = f
		if prev == null or prev.visibility[Body.Joint.L_WRIST] < DRAWN:
			_fail("the skeleton never recovers after a corrupt reading (%s)" % str(bad))


## The plugin sends all zeros while nobody is in the picture.
func _nobody_in_view() -> void:
	var smoother := PoseSmoother.new()
	var packet := _packet(_raised_arms(), 0.0)
	var real := PoseFrame.from_packet(packet)
	for i in 40:
		var p := packet.duplicate()
		if i >= 10 and i < 20:
			p.fill(0.0)
			p[1] = 0.75
		var raw := PoseFrame.from_packet(p)
		raw.timestamp = i * DT
		var f := smoother.filter(raw)
		_check_view(f)
		if i >= 20:
			_check_step(real, f, 0.02)


## MediaPipe guesses wildly while a wrist is hidden; the guess must not be drawn afterwards.
func _hidden_limb_returns() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var smoother := PoseSmoother.new()
	var packet := _packet(_raised_arms(), 0.0)
	var real := PoseFrame.from_packet(packet)
	var base := Body.PACKET_HEADER + Body.Joint.L_WRIST * 3
	for i in 40:
		var p := packet.duplicate()
		if i >= 10 and i < 25:
			p[base] = rng.randf()
			p[base + 1] = rng.randf()
			p[base + 2] = 0.05
		var raw := PoseFrame.from_packet(p)
		raw.timestamp = i * DT
		var f := smoother.filter(raw)
		if i >= 25:
			_check_step(real, f, 0.02)


func _camera_switch() -> void:
	var smoother := PoseSmoother.new()
	for i in 20:
		var aspect := 0.75 if i < 10 else 4.0 / 3.0
		var raw := PoseFrame.from_packet(_packet(_raised_arms(), 0.0, aspect))
		if i >= 10:
			for j in Body.JOINT_COUNT:
				raw.points[j].x += 0.3
		raw.timestamp = i * DT
		var f := smoother.filter(raw)
		_check_view(f)
		if i == 10:
			_check_step(raw, f, 0.02)


func _uneven_frame_rate() -> void:
	var lib := PoseLibrary.load_default()
	var chart := ChoreographyGenerator.generate(lib, 128.0, 0.0, 30.0, 1, 3, 8, "check", "check")
	var dancer := SimulatedDancer.new(lib, chart, 1.0, 3)
	var smoother := PoseSmoother.new()
	var t := 0.0
	var gaps: Array[float] = [0.016, 0.033, 0.0, 0.12, 0.04, 0.7, 0.05]
	for i in 200:
		var dt := gaps[i % gaps.size()]
		t += dt
		var raw := PoseFrame.from_packet(dancer.update(t, dt).to_packet())
		raw.timestamp = t
		var f := smoother.filter(raw)
		_check_view(f)
		for j in Body.JOINT_COUNT:
			if f.points[j].distance_to(raw.points[j]) > 0.35:
				_fail("joint %d lags %.2f behind the body on a slow phone" % [j, f.points[j].distance_to(raw.points[j])])


## Shoulders on top of the hips (bending towards the camera, or a bad detection).
func _collapsed_body() -> void:
	var f := PoseFrame.from_packet(_packet(_raised_arms(), 0.0))
	var hip := f.mid_hip()
	f.points[Body.Joint.L_SHOULDER] = hip + Vector2(-0.05, -0.002)
	f.points[Body.Joint.R_SHOULDER] = hip + Vector2(0.05, 0.002)
	_check_view(f)
	f.points.fill(hip)
	_check_view(f)
