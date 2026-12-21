class_name SafeArea
extends RefCounted
## Keeps a screen's content clear of the camera notch, rounded corners and gesture bar.


## Sets a full-screen MarginContainer's margins to at least `base` (left, top, right, bottom),
## and more where the phone's display is cut out.
static func apply(margin: MarginContainer, base: Vector4) -> void:
	var insets := Vector4.ZERO
	if OS.has_feature("mobile"):
		var window := DisplayServer.window_get_size()
		insets = insets_for(DisplayServer.get_display_safe_area(), window, margin.get_viewport_rect().size)
	margin.add_theme_constant_override("margin_left", int(maxf(base.x, insets.x + 8.0)))
	margin.add_theme_constant_override("margin_top", int(maxf(base.y, insets.y + 8.0)))
	margin.add_theme_constant_override("margin_right", int(maxf(base.z, insets.z + 8.0)))
	margin.add_theme_constant_override("margin_bottom", int(maxf(base.w, insets.w + 8.0)))


## Unusable border in game units (left, top, right, bottom) for a safe area in screen pixels.
static func insets_for(safe: Rect2i, window: Vector2i, view: Vector2) -> Vector4:
	if window.x <= 0 or window.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Vector4.ZERO
	var sx := view.x / window.x
	var sy := view.y / window.y
	return Vector4(maxf(safe.position.x * sx, 0.0), maxf(safe.position.y * sy, 0.0),
		maxf((window.x - safe.end.x) * sx, 0.0), maxf((window.y - safe.end.y) * sy, 0.0))
