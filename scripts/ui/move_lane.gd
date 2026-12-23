class_name MoveLane
extends Control
## The "note highway": upcoming pose cards slide from right to left into the NOW circle,
## like arrows in an arrow-dance game, but each note is a full-body pose.

const GRADE_COLORS: Array[Color] = [Color(1.0, 0.84, 0.25), Color(0.35, 1.0, 0.55), Color(0.4, 0.8, 1.0), Color(1.0, 0.3, 0.35)]

const BASE_CARD_SIZE := Vector2(150, 190)
const BASE_LOOK_AHEAD := 3.2   ## Seconds a card is visible before NOW at speed 1.0.
const BASE_HEIGHT := 250.0
const MIN_SCALE := 0.7
const MAX_SCALE := 1.5
const MIN_SPEED := 0.5
const MAX_SPEED := 2.0

@export var look_ahead := BASE_LOOK_AHEAD
@export var card_size := BASE_CARD_SIZE

var chart: Choreography
var library: PoseLibrary
var song_time := 0.0
var grades: Array[int] = []


## Faster cards = less time on screen before they reach NOW.
static func look_ahead_for(speed: float) -> float:
	return BASE_LOOK_AHEAD / clampf(speed, MIN_SPEED, MAX_SPEED)


## Lane height that fits cards of this size (the lane only grows, never shrinks below its base).
static func height_for(scale: float) -> float:
	return maxf(BASE_HEIGHT, BASE_CARD_SIZE.y * clampf(scale, MIN_SCALE, MAX_SCALE) + 60.0)


## Applies the card size and speed settings; returns the lane height to use.
func apply_style(scale: float, speed: float) -> float:
	card_size = BASE_CARD_SIZE * clampf(scale, MIN_SCALE, MAX_SCALE)
	look_ahead = look_ahead_for(speed)
	queue_redraw()
	return height_for(scale)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.0, 0.1, 0.55))
	var hit_x := size.x * 0.16
	var mid_y := size.y * 0.5
	var font := get_theme_default_font()
	draw_circle(Vector2(hit_x, mid_y), card_size.y * 0.58, Color(1, 1, 1, 0.08))
	draw_arc(Vector2(hit_x, mid_y), card_size.y * 0.58, 0.0, TAU, 48, Color(1, 0.4, 0.75, 0.9), 6.0, true)
	draw_string(font, Vector2(hit_x - 60, size.y - 10), tr("NOW"), HORIZONTAL_ALIGNMENT_CENTER, 120, 22, Color(1, 1, 1, 0.8))
	if chart == null or library == null:
		return
	var travel := size.x - hit_x - card_size.x * 0.5
	# Beat ticks.
	var first_beat := ceilf(chart.beat_at(song_time - 0.4))
	var b := first_beat
	while true:
		var bt := chart.time_of_beat(b)
		if bt > song_time + look_ahead:
			break
		var x := hit_x + (bt - song_time) / look_ahead * travel
		var strong := int(b) % 4 == 0
		draw_line(Vector2(x, size.y * (0.12 if strong else 0.3)), Vector2(x, size.y * (0.88 if strong else 0.7)),
			Color(1, 1, 1, 0.25 if strong else 0.1), 3.0 if strong else 2.0)
		b += 1.0
	var start := chart.next_move_index(song_time - 1.0)
	for i in range(chart.moves.size() - 1, start - 1, -1):
		var m: Dictionary = chart.moves[i]
		var dt := float(m["time"]) - song_time
		if dt > look_ahead or dt < -1.0:
			continue
		var x := hit_x + dt / look_ahead * travel
		var hold := chart.hold_seconds(m)
		if hold > 0.0:
			var x_end := hit_x + (dt + hold) / look_ahead * travel
			draw_rect(Rect2(Vector2(x, mid_y - 14), Vector2(maxf(x_end - x, 0.0), 28)), Color(1, 0.84, 0.25, 0.5))
		var grade := grades[i] if i < grades.size() else -1
		var border := Color(1, 1, 1, 0.9)
		if grade >= 0:
			border = GRADE_COLORS[grade]
		elif absf(dt) < 0.5:
			border = Color(1, 0.4, 0.75)
		var fade := clampf(1.0 + dt, 0.0, 1.0) if dt < 0.0 else 1.0
		var rect := Rect2(Vector2(x, mid_y) - card_size * 0.5, card_size)
		draw_rect(rect, Color(0.1, 0.02, 0.2, 0.85 * fade))
		draw_rect(rect, Color(border, fade), false, 5.0)
		var pose := library.get_pose(str(m["pose"]))
		SkeletonDrawer.draw_pose(self, pose, rect.get_center() + Vector2(0, -6), card_size.y * 0.19, 6.0, fade)
