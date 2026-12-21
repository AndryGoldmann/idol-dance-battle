class_name PoseLibrary
extends RefCounted
## Loads target dance poses from data/poses.json and generates mirrored variants.
##
## Each pose is a Dictionary:
##   id: String, name: String, hint: String, tier: int (0 = not used in charts, 1 easy .. 3 hard),
##   angles: PackedFloat32Array (one per Body.Bone, free bones use the standing angle),
##   mask: PackedByteArray (1 = this bone is scored)

const DEFAULT_PATH := "res://data/poses.json"

static var _default: PoseLibrary

var poses: Dictionary = {}      # id -> pose Dictionary
var order: Array[String] = []   # stable order (file order, mirrors right after originals)
var errors: Array[String] = []


static func load_default() -> PoseLibrary:
	if _default == null:
		_default = PoseLibrary.new()
		_default.load_file(DEFAULT_PATH)
	return _default


func load_file(path: String) -> bool:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		errors.append("Cannot read %s" % path)
		return false
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		errors.append("%s is not a JSON object" % path)
		return false
	return load_data(data)


func load_data(data: Dictionary) -> bool:
	poses.clear()
	order.clear()
	var list: Array = data.get("poses", [])
	for entry: Variant in list:
		if typeof(entry) != TYPE_DICTIONARY:
			errors.append("Pose entry is not an object")
			continue
		var pose := _parse_pose(entry)
		if pose.is_empty():
			continue
		_add(pose)
		var mirror_id: String = entry.get("mirror_id", "")
		if not mirror_id.is_empty():
			var m := {
				"id": mirror_id,
				"name": entry.get("mirror_name", pose["name"] + " (mirror)"),
				"hint": entry.get("mirror_hint", pose["hint"]),
				"tier": pose["tier"],
				"angles": Body.mirror_angles(pose["angles"]),
				"mask": Body.mirror_mask(pose["mask"]),
				"mirror_of": pose["id"],
			}
			pose["mirror_of"] = mirror_id
			_add(m)
	return errors.is_empty()


func _add(pose: Dictionary) -> void:
	var id: String = pose["id"]
	if poses.has(id):
		errors.append("Duplicate pose id '%s'" % id)
		return
	poses[id] = pose
	order.append(id)


func _parse_pose(entry: Dictionary) -> Dictionary:
	var id: String = entry.get("id", "")
	if id.is_empty():
		errors.append("Pose without id")
		return {}
	var angles := Body.standing_angles()
	var mask := PackedByteArray()
	mask.resize(Body.BONE_COUNT)
	var bones: Dictionary = entry.get("bones", {})
	for key: Variant in bones:
		var b := Body.bone_index(str(key))
		if b < 0:
			errors.append("Pose '%s' uses unknown bone '%s' (only body bones are allowed)" % [id, key])
			continue
		angles[b] = fposmod(float(bones[key]), 360.0)
		mask[b] = 1
	if mask.count(1) == 0:
		errors.append("Pose '%s' scores no bones" % id)
		return {}
	return {
		"id": id,
		"name": str(entry.get("name", id)),
		"hint": str(entry.get("hint", "")),
		"tier": int(entry.get("tier", 1)),
		"angles": angles,
		"mask": mask,
		"mirror_of": "",
	}


## Adds (or replaces) a pose the player captured in Dance Maker. Tier 0: never used by generated charts.
func add_custom(pose: Dictionary) -> void:
	var id := str(pose.get("id", ""))
	if id.is_empty():
		return
	if not poses.has(id):
		order.append(id)
	poses[id] = pose


func has_pose(id: String) -> bool:
	return poses.has(id)


func get_pose(id: String) -> Dictionary:
	return poses.get(id, {})


## Pose ids usable at a difficulty (0 easy, 1 normal, 2 hard).
func ids_for_difficulty(difficulty: int) -> Array[String]:
	var max_tier := clampi(difficulty + 1, 1, 3)
	var out: Array[String] = []
	for id in order:
		var tier: int = poses[id]["tier"]
		if tier >= 1 and tier <= max_tier:
			out.append(id)
	return out


## Mean absolute angle change between two poses over the bones either one scores.
func distance(a_id: String, b_id: String) -> float:
	var a := get_pose(a_id)
	var b := get_pose(b_id)
	if a.is_empty() or b.is_empty():
		return 180.0
	var a_angles: PackedFloat32Array = a["angles"]
	var b_angles: PackedFloat32Array = b["angles"]
	var a_mask: PackedByteArray = a["mask"]
	var b_mask: PackedByteArray = b["mask"]
	var total := 0.0
	var n := 0
	for i in Body.BONE_COUNT:
		if a_mask[i] == 1 or b_mask[i] == 1:
			total += absf(Body.angle_diff(a_angles[i], b_angles[i]))
			n += 1
	return total / n if n > 0 else 0.0
