class_name PoseButton
extends Button
## A pose card you can tap: the stick figure with its name below.

const NAME_SIZE := 17

var pose: Dictionary = {}
var selected := false:
	set(v):
		if v != selected:
			selected = v
			queue_redraw()


func _init(p: Dictionary = {}) -> void:
	pose = p
	flat = true
	focus_mode = Control.FOCUS_NONE
	mouse_filter = Control.MOUSE_FILTER_PASS  # Dragging on a card scrolls the list.
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(110, 150)
	clip_contents = true


func _draw() -> void:
	var box := Rect2(Vector2.ZERO, size).grow(-3.0)
	draw_rect(box, Color(0.1, 0.02, 0.2, 0.9) if not button_pressed else Color(0.5, 0.1, 0.35, 0.9))
	draw_rect(box, Color(1.0, 0.4, 0.75) if selected else Color(1, 1, 1, 0.35), false, 5.0 if selected else 2.0)
	# The widest pose (arms straight out) is 3.2 torso lengths, the tallest 4.2.
	var unit := minf(size.x / 3.5, (size.y - 30.0) / 4.6)
	SkeletonDrawer.draw_pose(self, pose, Vector2(size.x * 0.5, (size.y - 24.0) * 0.5), unit, 5.0)
	var font := get_theme_default_font()
	var text := I18n.numbered(str(pose.get("name", "")))
	var font_size := NAME_SIZE
	while font_size > 11 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > size.x - 14.0:
		font_size -= 1
	draw_string(font, Vector2(7, size.y - 12), text, HORIZONTAL_ALIGNMENT_CENTER, size.x - 14.0, font_size)
