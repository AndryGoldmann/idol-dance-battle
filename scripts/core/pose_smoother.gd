class_name PoseSmoother
extends RefCounted
## One Euro filter applied to every joint: removes camera jitter when the player holds a
## pose, but stays responsive during fast moves (cutoff grows with speed).
## Joints the camera can't see keep their last seen place (the model only guesses there), and
## start fresh when they come back, so limbs never fly in from a wrong position.
## Reference: Casiez, Roussel & Vogel, "1 Euro Filter", CHI 2012.

const TRACKED := 0.3   ## Visibility from which a joint is drawn (SkeletonDrawer) and filtered.

var min_cutoff := 2.0   ## Hz. Lower = smoother when still.
var beta := 2.5         ## Higher = less lag when moving fast.
var d_cutoff := 1.0     ## Hz, for the speed estimate.

var _has_prev := false
var _prev_time := 0.0
var _x := PackedVector2Array()
var _dx := PackedVector2Array()
var _tracked := PackedByteArray()   ## 1 = the joint was visible in the previous frame.
var _aspect := 0.0


func reset() -> void:
	_has_prev = false


func filter(frame: PoseFrame) -> PoseFrame:
	if frame == null:
		return null
	if frame.aspect != _aspect:
		_has_prev = false  # Another camera or a rotated picture: old positions don't fit.
	var out := frame.copy()
	if not _has_prev:
		_x = frame.points.duplicate()
		_dx = PackedVector2Array()
		_dx.resize(Body.JOINT_COUNT)
		_tracked.resize(Body.JOINT_COUNT)
		for j in Body.JOINT_COUNT:
			_tracked[j] = 1 if frame.visibility[j] >= TRACKED else 0
		_prev_time = frame.timestamp
		_aspect = frame.aspect
		_has_prev = true
		return out
	var dt := frame.timestamp - _prev_time
	if dt <= 0.0001:
		out.points = _x.duplicate()
		return out
	if dt > 0.5:
		# Long gap (tracking lost): restart instead of dragging old positions along.
		_has_prev = false
		return filter(frame)
	_prev_time = frame.timestamp
	var a_d := _alpha(d_cutoff, dt)
	for j in Body.JOINT_COUNT:
		if frame.visibility[j] < TRACKED:
			_tracked[j] = 0
			continue
		var raw := frame.points[j]
		if _tracked[j] == 0:
			_tracked[j] = 1
			_x[j] = raw
			_dx[j] = Vector2.ZERO
			continue
		var speed := (raw - _x[j]) / dt
		_dx[j] = _dx[j].lerp(speed, a_d)
		var cutoff := min_cutoff + beta * _dx[j].length()
		_x[j] = _x[j].lerp(raw, _alpha(cutoff, dt))
	out.points = _x.duplicate()
	return out


static func _alpha(cutoff: float, dt: float) -> float:
	var tau := 1.0 / (TAU * cutoff)
	return 1.0 / (1.0 + tau / dt)
