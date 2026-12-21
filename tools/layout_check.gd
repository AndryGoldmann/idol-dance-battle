## Opens every screen of the game at real phone sizes and reports controls that don't fit.
##
## Run by tools/validate_screens.py --godot PATH, or by hand:
##     godot --headless --path . -s res://tools/layout_check.gd
## Prints "LAYOUT_FAIL <scene> <size> <kind> <message>" per problem and "LAYOUT_DONE" at the end.
extends SceneTree

## Phone screens in pixels. The first one is the 1080x2340 test phone.
const SCREENS: Array[Vector2i] = [Vector2i(1080, 2340), Vector2i(720, 1280), Vector2i(1080, 2400), Vector2i(1440, 3200)]
const SCENES: Array[String] = ["main_menu", "song_select", "battle_setup", "dance_maker", "settings", "results", "dance_stage"]
const MIN_TOUCH := 48.0       ## Smallest side of something you tap, in game units (~7 mm).
const SLACK := 1.5            ## Rounding.

var _failures := 0
var _controls := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var state := root.get_node("GameState")
	root.get_node("PoseService").call("set_source", 3)  # The simulated dancer: no camera needed.
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	for screen in SCREENS:
		# The size the game lays out for: 720 wide, as tall as the phone's shape.
		var view := Vector2i(720, roundi(720.0 * screen.y / screen.x))
		root.content_scale_size = Vector2i.ZERO
		root.size = view
		for scene in SCENES:
			var path := "res://scenes/%s.tscn" % scene
			if not ResourceLoader.exists(path):
				continue
			if state.get("songs").size() > 0:
				state.set("song", state.get("songs")[0].duplicate())
			var node: Node = load(path).instantiate()
			root.add_child(node)
			for i in 4:
				await process_frame
			_check(node, node, Rect2(Vector2.ZERO, root.get_visible_rect().size), "%s %dx%d" % [scene, screen.x, screen.y])
			node.queue_free()
			await process_frame
	print("LAYOUT_DONE controls=%d failures=%d" % [_controls, _failures])
	quit(1 if _failures > 0 else 0)


func _fail(where: String, kind: String, c: Control, scene: Node, message: String) -> void:
	_failures += 1
	print("LAYOUT_FAIL %s %s %s %s" % [where, kind, scene.get_path_to(c), message])


func _check(n: Node, scene: Node, screen: Rect2, where: String) -> void:
	if n is Window:
		return
	var c := n as Control
	if c != null:
		if not c.is_visible_in_tree():
			return
		_controls += 1
		var rect := c.get_global_rect()
		var free := _is_scrolled(c)  # Scrolled content may be longer than the screen, but not wider.
		if rect.position.x < -SLACK or rect.end.x > screen.end.x + SLACK \
				or (not free and (rect.position.y < -SLACK or rect.end.y > screen.end.y + SLACK)):
			if not _is_decoration(c):
				_fail(where, "off_screen", c, scene, "at %s, screen is %s" % [rect, screen.size])
				return
		var touch := c is BaseButton or c is Slider or c is LineEdit
		if touch and minf(rect.size.x, rect.size.y) < MIN_TOUCH:
			_fail(where, "too_small", c, scene, "%d x %d is hard to hit with a finger" % [rect.size.x, rect.size.y])
		if c is Button and not (c as Button).text.is_empty() and not (c as Button).clip_text:
			var need := c.get_combined_minimum_size()
			if need.x > rect.size.x + SLACK:
				_fail(where, "text_cut", c, scene, "text needs %d, button is %d wide" % [need.x, rect.size.x])
		if c is Label and (c as Label).text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING \
				and (c as Label).autowrap_mode == TextServer.AUTOWRAP_OFF:
			pass  # Allowed to shorten its text.
		_check_overlap(c, scene, where)
	for child in n.get_children():
		_check(child, scene, screen, where)


## Siblings in a box must not cover each other.
func _check_overlap(parent: Control, scene: Node, where: String) -> void:
	if not parent is BoxContainer:
		return
	var shown: Array[Control] = []
	for child in parent.get_children():
		if child is Control and child.visible:
			shown.append(child)
	for i in range(1, shown.size()):
		var both := shown[i - 1].get_global_rect().intersection(shown[i].get_global_rect())
		if both.size.x > SLACK and both.size.y > SLACK:
			_fail(where, "overlap", shown[i], scene, "covers %s" % shown[i - 1].name)


func _is_scrolled(c: Control) -> bool:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer or (p is Control and p.clip_contents):
			return true
		p = p.get_parent()
	return false


## Backgrounds and effects may be bigger than the screen.
func _is_decoration(c: Control) -> bool:
	return c.mouse_filter == Control.MOUSE_FILTER_IGNORE and not c is Label
