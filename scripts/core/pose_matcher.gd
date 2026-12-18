class_name PoseMatcher
extends RefCounted
## Compares a detected PoseFrame with a target pose, bone by bone.
##
## Uses bone angles, so the score doesn't depend on how tall the player is or how far they
## stand from the phone. A camera roll offset (measured during calibration) is removed first.

const PERFECT_ANGLE := 18.0  ## Error (degrees) that still gives full marks for a bone.
const ZERO_ANGLE := 75.0     ## Error (degrees) that gives zero for a bone.
## Share of the score that comes from the worst limb, so one clearly wrong arm or leg
## costs a PERFECT even when the rest of the body is spot on.
const WORST_LIMB_SHARE := 0.5


## 1.0 at or under PERFECT_ANGLE, smooth cosine falloff to 0.0 at ZERO_ANGLE.
static func bone_score(abs_error: float, leniency := 1.0) -> float:
	var p := PERFECT_ANGLE * leniency
	var z := ZERO_ANGLE * leniency
	if abs_error <= p:
		return 1.0
	if abs_error >= z:
		return 0.0
	var t := (abs_error - p) / (z - p)
	return 0.5 * (1.0 + cos(t * PI))


## Returns:
##   score: float 0..1 (weighted over scored bones, blended with the worst limb)
##   limb_scores: PackedFloat32Array (Body.LIMB_COUNT), -1 for limbs the pose doesn't score
##   bone_errors: PackedFloat32Array signed degrees (target - player), NAN if not scored/visible
##   missing_limbs: Array[int] scored limbs the camera can't see
##   worst_bone: int (-1 if all good), hint: String
static func evaluate(frame: PoseFrame, pose: Dictionary, roll_offset := 0.0, leniency := 1.0) -> Dictionary:
	var result := {
		"score": 0.0,
		"limb_scores": PackedFloat32Array([-1.0, -1.0, -1.0, -1.0, -1.0]),
		"bone_errors": PackedFloat32Array(),
		"missing_limbs": [],
		"worst_bone": -1,
		"hint": "",
	}
	var errors := PackedFloat32Array()
	errors.resize(Body.BONE_COUNT)
	errors.fill(NAN)
	result["bone_errors"] = errors
	if pose.is_empty():
		return result
	var target: PackedFloat32Array = pose["angles"]
	var mask: PackedByteArray = pose["mask"]
	if frame == null:
		result["hint"] = "Step into the camera view"
		return result

	var limb_sum := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])
	var limb_weight := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0])
	var total := 0.0
	var weight_sum := 0.0
	var worst_bone := -1
	var worst_loss := 0.0
	var missing: Array[int] = []

	for b in Body.BONE_COUNT:
		if mask[b] == 0:
			continue
		var w: float = Body.BONE_WEIGHT[b]
		var limb: int = Body.BONE_LIMB[b]
		weight_sum += w
		limb_weight[limb] += w
		var angle := frame.bone_angle(b)
		if is_nan(angle):
			if not missing.has(limb):
				missing.append(limb)
			continue
		var err := Body.angle_diff(target[b], angle - roll_offset)
		errors[b] = err
		var s := bone_score(absf(err), leniency)
		total += s * w
		limb_sum[limb] += s * w
		var loss := (1.0 - s) * w
		if loss > worst_loss:
			worst_loss = loss
			worst_bone = b

	var limb_scores: PackedFloat32Array = result["limb_scores"]
	var worst_limb := 1.0
	for l in Body.LIMB_COUNT:
		if limb_weight[l] > 0.0:
			limb_scores[l] = limb_sum[l] / limb_weight[l]
			worst_limb = minf(worst_limb, limb_scores[l])
	result["limb_scores"] = limb_scores
	result["bone_errors"] = errors
	result["missing_limbs"] = missing
	var mean := total / weight_sum if weight_sum > 0.0 else 0.0
	result["score"] = lerpf(mean, minf(worst_limb, mean), WORST_LIMB_SHARE) if weight_sum > 0.0 else 0.0
	result["worst_bone"] = worst_bone if worst_loss > 0.15 else -1
	if not missing.is_empty():
		result["hint"] = "Can't see your %s" % Body.LIMB_NAMES[missing[0]].to_lower()
	elif worst_bone >= 0:
		var current := fposmod(target[worst_bone] - errors[worst_bone], 360.0)
		result["hint"] = correction_hint(worst_bone, current, target[worst_bone])
	return result


## Short instruction telling the player how to move one bone, e.g. "Raise left arm".
static func correction_hint(bone: int, current_angle: float, target_angle: float) -> String:
	var cur := Body.angle_to_dir(current_angle)
	var tgt := Body.angle_to_dir(target_angle)
	var d := tgt - cur
	if bone == Body.Bone.TORSO:
		if absf(Body.angle_diff(target_angle, 0.0)) < 6.0:
			return "Stand up straight"
		return "Lean left" if d.x < 0.0 else "Lean right"
	var limb_name := Body.LIMB_NAMES[Body.BONE_LIMB[bone]]
	var is_arm := Body.is_arm_bone(bone)
	if absf(d.y) >= absf(d.x):
		if d.y < 0.0:
			return ("Raise " if is_arm else "Lift ") + limb_name.to_lower()
		return "Lower " + limb_name.to_lower()
	var outward := (d.x < 0.0) == Body.is_left_bone(bone)
	return limb_name + (" wider" if outward else " closer")


## Direction (unit vector in mirror view) the player should move the end of a bone.
static func correction_direction(bone: int, current_angle: float, target_angle: float) -> Vector2:
	var d := Body.angle_to_dir(target_angle) - Body.angle_to_dir(current_angle)
	if bone == Body.Bone.TORSO:
		d.y = 0.0
	return d.normalized() if d.length_squared() > 1e-6 else Vector2.ZERO
