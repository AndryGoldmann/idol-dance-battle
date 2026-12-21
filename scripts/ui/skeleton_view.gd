class_name SkeletonView
extends Control
## Shows a tracked body (and optionally the target "ghost" pose over it).
## CAMERA fit lines the skeleton up with the camera preview; CENTER fit just centers it.

enum Fit { CAMERA, CENTER }

const MIN_TORSO := 0.06   ## Of the picture height.

@export var fit := Fit.CAMERA
@export var line_width := 14.0
@export var show_head := true
@export var ghost_color := Color(1.0, 0.95, 0.6, 0.45)

var frame: PoseFrame
var ghost_pose: Dictionary = {}
var ghost_roll := 0.0                       ## Camera roll, so the ghost lines up with the body.
var limb_scores := PackedFloat32Array()     ## When set, limbs are colored by accuracy.
var hint_bone := -1
var hint_dir := Vector2.ZERO
var tint := Color.WHITE


func set_frame(f: PoseFrame) -> void:
	frame = f
	queue_redraw()


func _draw() -> void:
	if frame == null:
		if not ghost_pose.is_empty():
			SkeletonDrawer.draw_pose(self, ghost_pose, size * Vector2(0.5, 0.45), size.y * 0.2, line_width * 1.3, 0.35)
		return
	var pts := _map_points(frame)
	var mid_hip := (pts[Body.Joint.L_HIP] + pts[Body.Joint.R_HIP]) * 0.5
	var mid_sh := (pts[Body.Joint.L_SHOULDER] + pts[Body.Joint.R_SHOULDER]) * 0.5
	var unit := maxf(mid_hip.distance_to(mid_sh), size.y * 0.05)
	if not ghost_pose.is_empty():
		var angles: PackedFloat32Array = (ghost_pose["angles"] as PackedFloat32Array).duplicate()
		for b in Body.BONE_COUNT:
			angles[b] = fposmod(angles[b] + ghost_roll, 360.0)
		var gpts := Body.forward_kinematics(angles, mid_hip, unit)
		var gvis := PackedFloat32Array()
		gvis.resize(Body.JOINT_COUNT)
		gvis.fill(1.0)
		var gcolors: Array[Color] = []
		for l in Body.LIMB_COUNT:
			gcolors.append(ghost_color)
		SkeletonDrawer.draw(self, gpts, gvis, line_width * 1.9, gcolors, 0.8, false)
	var colors: Array[Color] = []
	for l in Body.LIMB_COUNT:
		var c := SkeletonDrawer.LIMB_COLORS[l]
		if limb_scores.size() == Body.LIMB_COUNT and limb_scores[l] >= 0.0:
			c = SkeletonDrawer.score_color(limb_scores[l])
		colors.append(c * tint)
	SkeletonDrawer.draw(self, pts, frame.visibility, line_width, colors, 1.0, show_head)
	if hint_bone > 0 and hint_dir != Vector2.ZERO:
		var end := pts[Body.BONE_END[hint_bone]]
		SkeletonDrawer.draw_arrow(self, end, hint_dir, unit * 0.9, line_width * 0.9, Color(1, 1, 1, 0.95))


func _map_points(f: PoseFrame) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(Body.JOINT_COUNT)
	if fit == Fit.CAMERA:
		var img := Vector2(f.aspect, 1.0)
		var s := minf(size.x / img.x, size.y / img.y)
		var off := (size - img * s) * 0.5
		for j in Body.JOINT_COUNT:
			out[j] = off + f.points[j] * s
		return out
	# CENTER: scale so the torso is 18% of the height and raised arms and feet both fit.
	# The lower limit stops a badly seen torso (almost no length) from blowing the skeleton up.
	var torso := maxf(f.torso_length(), MIN_TORSO)
	# Arms stretched sideways need 3.2 torso lengths, so narrow views scale by their width.
	var s2 := minf(size.y * 0.18, size.x * 0.29) / torso
	var anchor := f.mid_hip()
	var target := size * Vector2(0.5, 0.58)
	for j in Body.JOINT_COUNT:
		out[j] = target + (f.points[j] - anchor) * s2
	return out
