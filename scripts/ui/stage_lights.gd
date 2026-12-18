class_name StageLights
extends Control
## Soft moving spotlights behind the UI, for a concert-stage feel. Pure decoration.

@export var light_count := 5
@export var speed := 0.25

var _t := 0.0
const COLORS: Array[Color] = [Color(1.0, 0.3, 0.7, 0.10), Color(0.4, 0.6, 1.0, 0.09), Color(0.8, 0.4, 1.0, 0.09)]


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(delta: float) -> void:
	_t += delta * speed
	queue_redraw()


func _draw() -> void:
	for i in light_count:
		var phase := _t + i * 1.7
		var center := Vector2(size.x * (0.5 + 0.42 * sin(phase * 0.9 + i)), size.y * (0.35 + 0.3 * cos(phase * 0.7 + i * 2.0)))
		var radius := size.x * (0.35 + 0.1 * sin(phase * 1.3))
		var c := COLORS[i % COLORS.size()]
		for k in 4:
			draw_circle(center, radius * (1.0 - k * 0.22), Color(c, c.a * (0.5 + k * 0.25)))
