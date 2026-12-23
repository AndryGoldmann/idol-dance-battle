class_name MessageBox
extends ColorRect
## A message or yes/no question in the middle of the screen, with buttons big enough for fingers.

@onready var _label: Label = %MessageLabel
@onready var _cancel_button: Button = %CancelButton
@onready var _ok_button: Button = %OkButton
@onready var _extra_button: Button = %ExtraButton

var _then := Callable()
var _extra := Callable()


func tell(text: String) -> void:
	_open(text, "OK", Callable())


## Runs `then` when the player presses the button called `ok_text`; Cancel does nothing.
## A third button called `extra_text` runs `extra`, if there is one.
func ask(text: String, ok_text: String, then: Callable, extra_text := "", extra := Callable()) -> void:
	_open(text, ok_text, then, extra_text, extra)


## Shows a text while something is loading, with only a Cancel button that runs `cancelled`.
func wait(text: String, cancelled: Callable) -> void:
	_open(text, "Cancel", cancelled)
	_cancel_button.visible = false
	_ok_button.grab_focus()


## Closes the box without answering. False if it wasn't open.
func close() -> bool:
	var was_open := visible
	visible = false
	_then = Callable()
	_extra = Callable()
	return was_open


func _open(text: String, ok_text: String, then: Callable, extra_text := "", extra := Callable()) -> void:
	_label.text = text
	_ok_button.text = ok_text
	_cancel_button.visible = then.is_valid()
	_extra_button.text = extra_text
	_extra_button.visible = extra.is_valid()
	_then = then
	_extra = extra
	visible = true
	(_cancel_button if then.is_valid() else _ok_button).grab_focus()


func _on_ok_pressed() -> void:
	var then := _then
	close()
	if then.is_valid():
		then.call()


func _on_extra_pressed() -> void:
	var extra := _extra
	close()
	if extra.is_valid():
		extra.call()


func _on_cancel_pressed() -> void:
	close()
