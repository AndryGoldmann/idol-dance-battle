class_name MoveLane
extends Control
## The "note highway": upcoming pose cards slide from right to left into the NOW circle,
## like arrows in an arrow-dance game, but each note is a full-body pose.
##
## Cards never cover each other. Where two moves are too close together for the chosen card size
## and speed (slow cards, or Hard's double-time bursts), that stretch of the lane is widened to one
## card per move and slides by faster, so every card still reaches NOW exactly on its beat.

const GRADE_COLORS: Array[Color] = [Color(1.0, 0.84, 0.25), Color(0.35, 1.0, 0.55), Color(0.4, 0.8, 1.0), Color(1.0, 0.3, 0.35)]

const BASE_CARD_SIZE := Vector2(150, 190)
const BASE_LOOK_AHEAD := 3.2   ## Seconds a card is visible before NOW at speed 1.0.
const BASE_HEIGHT := 250.0
const MIN_SCALE := 0.7
const MAX_SCALE := 1.5
const MIN_SPEED := 0.5
const MAX_SPEED := 2.0
const CARD_COLOR := Color(0.1, 0.02, 0.2, 0.85)
const GOLD_COLOR := Color(0.24, 0.14, 0.0, 0.94)        ## Card background with gold cards: dark, so the limbs stand out.
const GOLD_TRIM_COLOR := Color(1.0, 0.8, 0.25, 1.0)     ## Line inside a gold card.
const CARD_GAP := 12.0         ## Smallest space between two cards (pixels).

@export var look_ahead := BASE_LOOK_AHEAD
@export var card_size := BASE_CARD_SIZE

var chart: Choreography
var library: PoseLibrary
var song_time := 0.0
var gold := false  ## Gold cards. Borders keep their colours: those show the grade.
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


## Pixels per second where the cards have room. `travel` is the distance from NOW to the right edge.
func _speed_px(travel: float) -> float:
	return travel / look_ahead


## Lane distance (pixels) from song time `from` to song time `to`; negative if `to` is earlier.
## Two moves are always at least one card plus CARD_GAP apart.
func lane_distance(from: float, to: float, travel: float) -> float:
	if to < from:
		return -lane_distance(to, from, travel)
	var px := _speed_px(travel)
	var slot := card_size.x + CARD_GAP
	var total := 0.0
	var t := from
	var i := chart.next_move_index(from)
	while i < chart.moves.size() and t < to:
		var next := float(chart.moves[i]["time"])
		var stop := minf(next, to)
		var speed := px
		if i > 0:
			speed = maxf(px, slot / maxf(next - float(chart.moves[i - 1]["time"]), 0.001))
		total += (stop - t) * speed
		t = stop
		i += 1
	return total + maxf(to - t, 0.0) * px


## The move to highlight: the one closest to its beat, if that is less than 0.5 s away. Only one, so
## fast bursts don't light up several cards.
func highlighted_move() -> int:
	var next := chart.next_move_index(song_time)
	var best := -1
	var best_dt := 0.5
	for i: int in [next - 1, next]:
		if i >= 0 and i < chart.moves.size():
			var dt := absf(float(chart.moves[i]["time"]) - song_time)
			if dt < best_dt:
				best = i
				best_dt = dt
	return best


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
		var ahead := lane_distance(song_time, bt, travel)
		if ahead > travel:
			break
		var x := hit_x + ahead
		var strong := int(b) % 4 == 0
		draw_line(Vector2(x, size.y * (0.12 if strong else 0.3)), Vector2(x, size.y * (0.88 if strong else 0.7)),
			Color(1, 1, 1, 0.25 if strong else 0.1), 3.0 if strong else 2.0)
		b += 1.0
	var highlighted := highlighted_move()
	for i in range(chart.next_move_index(song_time - 1.0), chart.moves.size()):
		var m: Dictionary = chart.moves[i]
		var move_time := float(m["time"])
		var dt := move_time - song_time
		var ahead := lane_distance(song_time, move_time, travel)
		if ahead > travel:
			break
		var x := hit_x + ahead
		var hold := chart.hold_seconds(m)
		if hold > 0.0:
			var x_end := hit_x + lane_distance(song_time, move_time + hold, travel)
			draw_rect(Rect2(Vector2(x, mid_y - 14), Vector2(maxf(x_end - x, 0.0), 28)), Color(1, 0.84, 0.25, 0.5))
		var grade := grades[i] if i < grades.size() else -1
		var border := Color(1, 1, 1, 0.9)
		if grade >= 0:
			border = GRADE_COLORS[grade]
		elif i == highlighted:
			border = Color(1, 0.4, 0.75)
		var fade := clampf(1.0 + dt, 0.0, 1.0) if dt < 0.0 else 1.0
		var rect := Rect2(Vector2(x, mid_y) - card_size * 0.5, card_size)
		var back := GOLD_COLOR if gold else CARD_COLOR
		draw_rect(rect, Color(back, back.a * fade))
		if gold:
			draw_rect(rect.grow(-9.0), Color(GOLD_TRIM_COLOR, GOLD_TRIM_COLOR.a * fade), false, 4.0)
		draw_rect(rect, Color(border, fade), false, 5.0)
		var pose := library.get_pose(str(m["pose"]))
		SkeletonDrawer.draw_pose(self, pose, rect.get_center() + Vector2(0, -6), card_size.y * 0.19, 6.0, fade)
