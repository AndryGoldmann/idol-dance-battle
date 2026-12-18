class_name DebugOverlay
extends CanvasLayer
## Performance readout for device testing: game FPS, body-tracking rate, pose age and the
## phone's pose-processing time. Toggle with F3, a three-finger tap, or Settings.

const REFRESH_SEC := 0.25

var _label: Label
var _timer := 0.0
var _touches := {}


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.position = Vector2(8, 8)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.6)
	style.set_content_margin_all(8)
	style.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", style)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 18)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_label)
	add_child(panel)
	visible = bool(GameState.settings.get("show_debug", false))


func set_enabled(on: bool) -> void:
	visible = on
	GameState.settings["show_debug"] = on


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		set_enabled(not visible)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_touches[touch.index] = true
			if _touches.size() == 3:
				set_enabled(not visible)
		else:
			_touches.erase(touch.index)


func _process(delta: float) -> void:
	if not visible:
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = REFRESH_SEC
	_label.text = text_for(Engine.get_frames_per_second(), PoseService.pose_rate,
		PoseService.pose_age_msec(), PoseService.processing_ms(), PoseService.active_name())


static func text_for(fps: float, pose_rate: float, age_msec: int, processing: float, source: String) -> String:
	var lines := PackedStringArray()
	lines.append("FPS %d   tracking %.0f/s" % [roundi(fps), pose_rate])
	lines.append("pose age %s" % ("-" if age_msec < 0 else "%d ms" % age_msec))
	if processing > 0.0:
		lines.append("phone pose model %.0f ms" % processing)
	lines.append(source)
	return "\n".join(lines)
