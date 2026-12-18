class_name SkeletonDrawer
extends RefCounted
## Draws body skeletons (stick figures) on any CanvasItem. Body joints only; the head circle
## is decoration placed above the shoulders, not a tracked face.

const LIMB_COLORS: Array[Color] = [
	Color(1.0, 1.0, 1.0),        # body
	Color(1.0, 0.37, 0.64),      # left arm (pink)
	Color(0.37, 0.83, 1.0),      # right arm (cyan)
	Color(1.0, 0.7, 0.28),       # left leg (orange)
	Color(0.61, 0.48, 1.0),      # right leg (violet)
]
const GOOD := Color(0.35, 1.0, 0.55)
const OK := Color(1.0, 0.86, 0.3)
const BAD := Color(1.0, 0.3, 0.35)


static func score_color(score: float) -> Color:
	if score < 0.0:
		return LIMB_COLORS[0]
	if score >= 0.5:
		return OK.lerp(GOOD, clampf((score - 0.5) / 0.4, 0.0, 1.0))
	return BAD.lerp(OK, clampf(score / 0.5, 0.0, 1.0))


## pts/vis in Joint order (already in canvas coordinates). colors: one per Body.Limb.
static func draw(ci: CanvasItem, pts: PackedVector2Array, vis: PackedFloat32Array, width: float,
		colors: Array[Color], alpha := 1.0, draw_head := true, min_vis := 0.3) -> void:
	var body_color := colors[Body.Limb.TORSO]
	body_color.a *= alpha
	var ls := Body.Joint.L_SHOULDER
	var rs := Body.Joint.R_SHOULDER
	var lh := Body.Joint.L_HIP
	var rh := Body.Joint.R_HIP
	var mid_s := (pts[ls] + pts[rs]) * 0.5
	var mid_h := (pts[lh] + pts[rh]) * 0.5
	var torso_ok := vis[ls] >= min_vis and vis[rs] >= min_vis and vis[lh] >= min_vis and vis[rh] >= min_vis
	if torso_ok:
		var torso_poly := PackedVector2Array([pts[ls], pts[rs], pts[rh], pts[lh]])
		ci.draw_colored_polygon(torso_poly, Color(body_color, body_color.a * 0.18))
		ci.draw_line(mid_s, mid_h, body_color, width, true)
	_seg(ci, pts, vis, ls, rs, body_color, width, min_vis)
	_seg(ci, pts, vis, lh, rh, body_color, width, min_vis)
	for b in range(1, Body.BONE_COUNT):
		var c := colors[Body.BONE_LIMB[b]]
		c.a *= alpha
		var w := width * (0.7 if b == Body.Bone.L_FOOT or b == Body.Bone.R_FOOT else 1.0)
		_seg(ci, pts, vis, Body.BONE_START[b], Body.BONE_END[b], c, w, min_vis)
	_seg(ci, pts, vis, Body.Joint.L_ANKLE, Body.Joint.L_HEEL, Color(colors[Body.Limb.LEFT_LEG], alpha), width * 0.6, min_vis)
	_seg(ci, pts, vis, Body.Joint.R_ANKLE, Body.Joint.R_HEEL, Color(colors[Body.Limb.RIGHT_LEG], alpha), width * 0.6, min_vis)
	for j in Body.JOINT_COUNT:
		if vis[j] >= min_vis:
			ci.draw_circle(pts[j], width * 0.62, Color(1, 1, 1, alpha))
	if draw_head and torso_ok:
		var up := mid_s - mid_h
		var torso_len := up.length()
		if torso_len > 1.0:
			var center := mid_s + up / torso_len * torso_len * 0.36
			ci.draw_circle(center, torso_len * 0.2, Color(body_color, body_color.a * 0.25))
			ci.draw_arc(center, torso_len * 0.2, 0.0, TAU, 32, body_color, width * 0.6, true)


static func _seg(ci: CanvasItem, pts: PackedVector2Array, vis: PackedFloat32Array, a: int, b: int,
		color: Color, width: float, min_vis: float) -> void:
	if vis[a] >= min_vis and vis[b] >= min_vis:
		ci.draw_line(pts[a], pts[b], color, width, true)


static func draw_arrow(ci: CanvasItem, from: Vector2, dir: Vector2, length: float, width: float, color: Color) -> void:
	if dir.length_squared() < 1e-6:
		return
	var d := dir.normalized()
	var tip := from + d * length
	ci.draw_line(from, tip - d * width * 1.2, color, width, true)
	var side := Vector2(-d.y, d.x) * width * 1.5
	ci.draw_colored_polygon(PackedVector2Array([tip, tip - d * width * 2.6 + side, tip - d * width * 2.6 - side]), color)


## Stick figure for a pose Dictionary (from PoseLibrary), centered on `center`.
static func draw_pose(ci: CanvasItem, pose: Dictionary, center: Vector2, unit: float, width: float, alpha := 1.0) -> void:
	if pose.is_empty():
		return
	var angles: PackedFloat32Array = pose["angles"]
	var mask: PackedByteArray = pose["mask"]
	var pts := Body.forward_kinematics(angles, center + Vector2(0, unit * 0.25), unit)
	var vis := PackedFloat32Array()
	vis.resize(Body.JOINT_COUNT)
	vis.fill(1.0)
	var colors: Array[Color] = LIMB_COLORS.duplicate()
	# Free (unscored) limbs are drawn faded.
	for l in Body.LIMB_COUNT:
		var scored := false
		for b in Body.BONE_COUNT:
			if Body.BONE_LIMB[b] == l and mask[b] == 1:
				scored = true
		if not scored:
			colors[l] = Color(colors[l], 0.3)
	draw(ci, pts, vis, width, colors, alpha)
