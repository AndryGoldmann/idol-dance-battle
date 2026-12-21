class_name PoseFrame
extends RefCounted
## One detected body pose (16 joints, body only). See Body for coordinate conventions.

const MIN_VISIBILITY := 0.5
const MAX_COORD := 4.0     ## Joints further outside the picture than this are bad readings.
const MIN_ASPECT := 0.2
const MAX_ASPECT := 5.0

## Joints that must be visible for "full body in frame".
const REQUIRED_JOINTS: Array[int] = [
	Body.Joint.L_SHOULDER, Body.Joint.R_SHOULDER, Body.Joint.L_HIP, Body.Joint.R_HIP,
	Body.Joint.L_KNEE, Body.Joint.R_KNEE, Body.Joint.L_ANKLE, Body.Joint.R_ANKLE,
]

var points := PackedVector2Array()
var visibility := PackedFloat32Array()
var timestamp := 0.0
var aspect := 1.0


func _init() -> void:
	points.resize(Body.JOINT_COUNT)
	visibility.resize(Body.JOINT_COUNT)


## Builds a frame from a pose packet ([t, aspect, x, y, v, ...]). Returns null if malformed.
## Broken numbers (NaN, infinity, far outside the picture) only hide the joint they belong to.
static func from_packet(packet: PackedFloat32Array) -> PoseFrame:
	if packet.size() != Body.PACKET_SIZE or not is_finite(packet[0]):
		return null
	var image_aspect := packet[1]
	if not is_finite(image_aspect) or image_aspect < MIN_ASPECT or image_aspect > MAX_ASPECT:
		return null
	var f := PoseFrame.new()
	f.timestamp = packet[0]
	f.aspect = image_aspect
	for j in Body.JOINT_COUNT:
		var base := Body.PACKET_HEADER + j * 3
		var x := packet[base]
		var y := packet[base + 1]
		var v := packet[base + 2]
		if not (is_finite(x) and is_finite(y) and is_finite(v)) or absf(x) > MAX_COORD or absf(y) > MAX_COORD:
			continue  # Stays at (0, 0) with visibility 0: not drawn, not scored.
		f.points[j] = Vector2(x * image_aspect, y)
		f.visibility[j] = clampf(v, 0.0, 1.0)
	return f


## Builds a fully visible frame from bone angles (used by the simulator and tests).
static func from_angles(angles: PackedFloat32Array, origin: Vector2, unit: float, time: float, image_aspect := 0.75) -> PoseFrame:
	var f := PoseFrame.new()
	f.timestamp = time
	f.aspect = image_aspect
	f.points = Body.forward_kinematics(angles, origin, unit)
	f.visibility.fill(1.0)
	return f


func to_packet() -> PackedFloat32Array:
	var p := PackedFloat32Array()
	p.resize(Body.PACKET_SIZE)
	p[0] = timestamp
	p[1] = aspect
	for j in Body.JOINT_COUNT:
		var base := Body.PACKET_HEADER + j * 3
		p[base] = points[j].x / aspect
		p[base + 1] = points[j].y
		p[base + 2] = visibility[j]
	return p


func copy() -> PoseFrame:
	var f := PoseFrame.new()
	f.points = points.duplicate()
	f.visibility = visibility.duplicate()
	f.timestamp = timestamp
	f.aspect = aspect
	return f


func is_joint_visible(joint: int, min_vis := MIN_VISIBILITY) -> bool:
	return visibility[joint] >= min_vis


func mid_hip() -> Vector2:
	return (points[Body.Joint.L_HIP] + points[Body.Joint.R_HIP]) * 0.5


func mid_shoulder() -> Vector2:
	return (points[Body.Joint.L_SHOULDER] + points[Body.Joint.R_SHOULDER]) * 0.5


func torso_length() -> float:
	return mid_hip().distance_to(mid_shoulder())


func bone_visible(bone: int, min_vis := MIN_VISIBILITY) -> bool:
	if bone == Body.Bone.TORSO:
		for j in [Body.Joint.L_SHOULDER, Body.Joint.R_SHOULDER, Body.Joint.L_HIP, Body.Joint.R_HIP]:
			if visibility[j] < min_vis:
				return false
		return true
	return visibility[Body.BONE_START[bone]] >= min_vis and visibility[Body.BONE_END[bone]] >= min_vis


func bone_vector(bone: int) -> Vector2:
	if bone == Body.Bone.TORSO:
		return mid_shoulder() - mid_hip()
	return points[Body.BONE_END[bone]] - points[Body.BONE_START[bone]]


## Compass angle of a bone in degrees, or NAN when it can't be seen.
func bone_angle(bone: int, min_vis := MIN_VISIBILITY) -> float:
	if not bone_visible(bone, min_vis):
		return NAN
	var v := bone_vector(bone)
	if v.length_squared() < 1e-10:
		return NAN
	return Body.dir_to_angle(v)


func bone_angles(min_vis := MIN_VISIBILITY) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(Body.BONE_COUNT)
	for b in Body.BONE_COUNT:
		out[b] = bone_angle(b, min_vis)
	return out


func full_body_visible(min_vis := MIN_VISIBILITY) -> bool:
	for j in REQUIRED_JOINTS:
		if visibility[j] < min_vis:
			return false
	return true


## Which required joints are missing, for "step back" style guidance.
func framing_hint(min_vis := MIN_VISIBILITY) -> String:
	var upper_ok := visibility[Body.Joint.L_SHOULDER] >= min_vis and visibility[Body.Joint.R_SHOULDER] >= min_vis
	var lower_ok := visibility[Body.Joint.L_ANKLE] >= min_vis and visibility[Body.Joint.R_ANKLE] >= min_vis
	if not upper_ok and not lower_ok:
		return "Step into the camera view"
	if not lower_ok:
		return "Step back: we can't see your feet"
	if not upper_ok:
		return "Step back: we can't see your shoulders"
	if not full_body_visible(min_vis):
		return "Stand in the middle of the frame"
	return ""
