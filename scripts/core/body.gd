class_name Body
extends RefCounted
## Body-only skeleton shared by every pose source (Android camera, webcam bridge, simulator).
##
## Face and finger landmarks are deliberately discarded at the source: the game only
## tracks shoulders, elbows, wrists (hands), hips, knees, ankles, heels and toes (feet).
##
## Coordinate conventions
## - Points are in "mirror view": the player's LEFT side appears on the LEFT of the screen,
##   exactly like a dance-studio mirror.
## - Points are aspect-corrected: x in [0, aspect], y in [0, 1] (y grows downwards), where
##   aspect = image_width / image_height. This keeps angles undistorted.
## - Bone angles are compass degrees: 0 = up, 90 = screen right, 180 = down, 270 = screen left.
##
## Pose packet (what the Android plugin and tools/pose_bridge.py send):
##   [timestamp_seconds, aspect, x0, y0, v0, x1, y1, v1, ...]  -> 2 + 16 * 3 = 50 floats
##   x is normalised by image width (0..1, already mirrored), y by image height, v = visibility.

enum Joint {
	L_SHOULDER, R_SHOULDER, L_ELBOW, R_ELBOW, L_WRIST, R_WRIST,
	L_HIP, R_HIP, L_KNEE, R_KNEE, L_ANKLE, R_ANKLE, L_HEEL, R_HEEL, L_TOE, R_TOE,
}

const JOINT_COUNT := 16

## MediaPipe Pose landmark index for each Joint, in Joint order.
## Body only: 11-16 (arms) and 23-32 (legs and feet). Face (0-10) and fingers (17-22) are excluded.
## Must stay identical to BODY_LANDMARKS in android_plugin/.../IdolPosePlugin.kt and
## tools/pose_bridge.py (tools/validate_project.py checks this).
const MEDIAPIPE_INDEX: Array[int] = [11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32]

const PACKET_HEADER := 2
const PACKET_SIZE := 50

enum Bone {
	TORSO, L_UPPER_ARM, L_FOREARM, R_UPPER_ARM, R_FOREARM,
	L_THIGH, L_SHIN, L_FOOT, R_THIGH, R_SHIN, R_FOOT,
}

const BONE_COUNT := 11
const BONE_KEYS: Array[String] = [
	"torso", "l_upper_arm", "l_forearm", "r_upper_arm", "r_forearm",
	"l_thigh", "l_shin", "l_foot", "r_thigh", "r_shin", "r_foot",
]

## Start/end joint of each bone. TORSO is special: mid-hip -> mid-shoulder (-1 marks it).
const BONE_START: Array[int] = [-1, Joint.L_SHOULDER, Joint.L_ELBOW, Joint.R_SHOULDER, Joint.R_ELBOW,
	Joint.L_HIP, Joint.L_KNEE, Joint.L_ANKLE, Joint.R_HIP, Joint.R_KNEE, Joint.R_ANKLE]
const BONE_END: Array[int] = [-1, Joint.L_ELBOW, Joint.L_WRIST, Joint.R_ELBOW, Joint.R_WRIST,
	Joint.L_KNEE, Joint.L_ANKLE, Joint.L_TOE, Joint.R_KNEE, Joint.R_ANKLE, Joint.R_TOE]

## Bone that mirrors each bone (left <-> right).
const MIRROR_BONE: Array[int] = [Bone.TORSO, Bone.R_UPPER_ARM, Bone.R_FOREARM, Bone.L_UPPER_ARM, Bone.L_FOREARM,
	Bone.R_THIGH, Bone.R_SHIN, Bone.R_FOOT, Bone.L_THIGH, Bone.L_SHIN, Bone.L_FOOT]

## How much each bone counts in the score. Feet are seen almost end-on by a front camera,
## so they count little.
const BONE_WEIGHT: Array[float] = [1.0, 1.0, 0.8, 1.0, 0.8, 1.0, 0.8, 0.3, 1.0, 0.8, 0.3]

enum Limb { TORSO, LEFT_ARM, RIGHT_ARM, LEFT_LEG, RIGHT_LEG }

const LIMB_COUNT := 5
const LIMB_NAMES: Array[String] = ["Body", "Left arm", "Right arm", "Left leg", "Right leg"]
const BONE_LIMB: Array[int] = [Limb.TORSO, Limb.LEFT_ARM, Limb.LEFT_ARM, Limb.RIGHT_ARM, Limb.RIGHT_ARM,
	Limb.LEFT_LEG, Limb.LEFT_LEG, Limb.LEFT_LEG, Limb.RIGHT_LEG, Limb.RIGHT_LEG, Limb.RIGHT_LEG]

## Default proportions used to draw poses, in torso lengths.
const TORSO_LEN := 1.0
const SHOULDER_HALF_WIDTH := 0.42
const HIP_HALF_WIDTH := 0.22
const UPPER_ARM_LEN := 0.62
const FOREARM_LEN := 0.55
const THIGH_LEN := 0.88
const SHIN_LEN := 0.85
const FOOT_LEN := 0.24

## Relaxed standing pose (compass degrees), used for bones a pose leaves free.
const STANDING_ANGLES: Array[float] = [0.0, 192.0, 186.0, 168.0, 174.0, 186.0, 180.0, 205.0, 174.0, 180.0, 155.0]


static func angle_to_dir(degrees: float) -> Vector2:
	var r := deg_to_rad(degrees)
	return Vector2(sin(r), -cos(r))


static func dir_to_angle(v: Vector2) -> float:
	return fposmod(rad_to_deg(atan2(v.x, -v.y)), 360.0)


## Signed shortest difference a - b in degrees, in [-180, 180).
static func angle_diff(a: float, b: float) -> float:
	return wrapf(a - b, -180.0, 180.0)


static func mirror_angle(a: float) -> float:
	return fposmod(360.0 - a, 360.0)


static func is_left_bone(bone: int) -> bool:
	return bone in [Bone.L_UPPER_ARM, Bone.L_FOREARM, Bone.L_THIGH, Bone.L_SHIN, Bone.L_FOOT]


static func is_arm_bone(bone: int) -> bool:
	return bone in [Bone.L_UPPER_ARM, Bone.L_FOREARM, Bone.R_UPPER_ARM, Bone.R_FOREARM]


static func standing_angles() -> PackedFloat32Array:
	return PackedFloat32Array(STANDING_ANGLES)


static func bone_index(key: String) -> int:
	return BONE_KEYS.find(key)


## Mirror a full set of bone angles (swap left/right and reflect horizontally).
static func mirror_angles(angles: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(BONE_COUNT)
	for b in BONE_COUNT:
		out[MIRROR_BONE[b]] = mirror_angle(angles[b])
	return out


static func mirror_mask(mask: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(BONE_COUNT)
	for b in BONE_COUNT:
		out[MIRROR_BONE[b]] = mask[b]
	return out


## Forward kinematics: bone angles -> joint positions (Joint order).
## origin = mid-hip position, unit = torso length in output units.
static func forward_kinematics(angles: PackedFloat32Array, origin: Vector2, unit: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.resize(JOINT_COUNT)
	var torso_dir := angle_to_dir(angles[Bone.TORSO])
	var neck := origin + torso_dir * TORSO_LEN * unit
	# Perpendicular pointing to screen-right when the torso is upright.
	var side := Vector2(-torso_dir.y, torso_dir.x)
	pts[Joint.L_SHOULDER] = neck - side * SHOULDER_HALF_WIDTH * unit
	pts[Joint.R_SHOULDER] = neck + side * SHOULDER_HALF_WIDTH * unit
	pts[Joint.L_HIP] = origin - side * HIP_HALF_WIDTH * unit
	pts[Joint.R_HIP] = origin + side * HIP_HALF_WIDTH * unit
	pts[Joint.L_ELBOW] = pts[Joint.L_SHOULDER] + angle_to_dir(angles[Bone.L_UPPER_ARM]) * UPPER_ARM_LEN * unit
	pts[Joint.L_WRIST] = pts[Joint.L_ELBOW] + angle_to_dir(angles[Bone.L_FOREARM]) * FOREARM_LEN * unit
	pts[Joint.R_ELBOW] = pts[Joint.R_SHOULDER] + angle_to_dir(angles[Bone.R_UPPER_ARM]) * UPPER_ARM_LEN * unit
	pts[Joint.R_WRIST] = pts[Joint.R_ELBOW] + angle_to_dir(angles[Bone.R_FOREARM]) * FOREARM_LEN * unit
	pts[Joint.L_KNEE] = pts[Joint.L_HIP] + angle_to_dir(angles[Bone.L_THIGH]) * THIGH_LEN * unit
	pts[Joint.L_ANKLE] = pts[Joint.L_KNEE] + angle_to_dir(angles[Bone.L_SHIN]) * SHIN_LEN * unit
	pts[Joint.R_KNEE] = pts[Joint.R_HIP] + angle_to_dir(angles[Bone.R_THIGH]) * THIGH_LEN * unit
	pts[Joint.R_ANKLE] = pts[Joint.R_KNEE] + angle_to_dir(angles[Bone.R_SHIN]) * SHIN_LEN * unit
	var l_foot := angle_to_dir(angles[Bone.L_FOOT])
	var r_foot := angle_to_dir(angles[Bone.R_FOOT])
	pts[Joint.L_TOE] = pts[Joint.L_ANKLE] + l_foot * FOOT_LEN * unit
	pts[Joint.R_TOE] = pts[Joint.R_ANKLE] + r_foot * FOOT_LEN * unit
	pts[Joint.L_HEEL] = pts[Joint.L_ANKLE] - l_foot * FOOT_LEN * 0.25 * unit
	pts[Joint.R_HEEL] = pts[Joint.R_ANKLE] - r_foot * FOOT_LEN * 0.25 * unit
	return pts
