class_name Stepper
extends VBoxContainer
## A number with big - and + buttons (SpinBox arrows are far too small for a finger). Hold a
## button to keep counting; tap the number to type it.

signal value_changed(value: float)

const HOLD_DELAY := 0.45
const HOLD_REPEAT := 0.06

@export var title := ""
@export var min_value := 0.0
@export var max_value := 100.0
@export var step := 1.0
@export var decimals := 1
@export var suffix := ""

var value := 0.0

var _edit: LineEdit
var _hold_dir := 0
var _hold_left := 0.0


func _ready() -> void:
	add_theme_constant_override("separation", 0)
	var label := Label.new()
	label.text = title
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 20)
	add_child(label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(row)
	row.add_child(_button("-", -1))
	_edit = LineEdit.new()
	_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	_edit.select_all_on_focus = true
	_edit.theme_type_variation = &"CompactEdit"
	_edit.text_submitted.connect(func(_t: String) -> void: _edit.release_focus())
	_edit.focus_exited.connect(_on_typed)
	row.add_child(_edit)
	row.add_child(_button("+", 1))
	_show()


func _button(text: String, dir: int) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"CompactButton"
	b.custom_minimum_size = Vector2(62, 0)
	b.focus_mode = Control.FOCUS_NONE
	b.button_down.connect(func() -> void:
		_hold_dir = dir
		_hold_left = HOLD_DELAY
		_change(value + dir * step))
	b.button_up.connect(func() -> void: _hold_dir = 0)
	return b


func _process(delta: float) -> void:
	if _hold_dir == 0:
		return
	_hold_left -= delta
	if _hold_left <= 0.0:
		_hold_left = HOLD_REPEAT
		_change(value + _hold_dir * step)


func set_value_no_signal(v: float) -> void:
	value = clampf(v, min_value, max_value)
	_show()


func _change(v: float) -> void:
	var old := value
	set_value_no_signal(snappedf(v, pow(10.0, -decimals)))
	if value != old:
		value_changed.emit(value)


func _on_typed() -> void:
	var text := _edit.text.replace(suffix, "").replace(",", ".").strip_edges()
	if text.is_valid_float():
		_change(text.to_float())
	_show()


func _show() -> void:
	if _edit == null:
		return  # Not on screen yet; _ready() shows the value.
	_edit.text = String.num(value, decimals).pad_decimals(decimals) + suffix
