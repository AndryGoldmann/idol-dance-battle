class_name PoseProvider
extends Node
## Base class for anything that produces body poses (phone camera, webcam bridge, simulator).
## PoseService owns the providers and calls poll() every frame.

signal status_changed(text: String)

var status_text := ""

## Width of the camera image the game wants to draw (0 = none). See PoseService.CameraView.
var preview_width := 0

var _preview_tex: ImageTexture
var _preview_img: Image
var _preview_msec := -1
var _preview_synthetic := false


func provider_name() -> String:
	return "None"


func is_available() -> bool:
	return true


func start() -> void:
	pass


func stop() -> void:
	pass


## Newest pose since the last call, or null if nothing new arrived.
func poll() -> PoseFrame:
	return null


## Average milliseconds the tracker needs per camera frame, or -1 if unknown.
func processing_ms() -> float:
	return -1.0


func set_preview_width(width: int) -> void:
	preview_width = maxi(width, 0)


## Camera image to show behind the skeleton: upright and NOT mirrored (the stage flips it).
## Null when this source has no camera or no image was asked for.
func get_preview_texture() -> Texture2D:
	if preview_width <= 0:
		return null
	_fetch_preview()
	return _preview_tex


## The newest camera image (kept in memory only, never saved), or null.
func get_preview_image() -> Image:
	return _preview_img if preview_width > 0 else null


## Milliseconds since the newest camera image arrived, or -1 if there is none.
func preview_age_msec() -> int:
	return Time.get_ticks_msec() - _preview_msec if _preview_msec >= 0 else -1


## True when the image is a generated test picture rather than a real camera.
func preview_is_synthetic() -> bool:
	return _preview_synthetic


## Sources with a camera override this to pick up a new image with _set_preview_image().
func _fetch_preview() -> void:
	pass


func _set_preview_image(img: Image, synthetic := false) -> void:
	if img == null or img.is_empty():
		return
	if _preview_tex == null or Vector2i(_preview_tex.get_size()) != img.get_size() \
			or _preview_tex.get_format() != img.get_format():
		_preview_tex = ImageTexture.create_from_image(img)
	else:
		_preview_tex.update(img)
	_preview_img = img
	_preview_msec = Time.get_ticks_msec()
	_preview_synthetic = synthetic


func _clear_preview() -> void:
	_preview_tex = null
	_preview_img = null
	_preview_msec = -1
	_preview_synthetic = false


func _set_status(text: String) -> void:
	status_text = text
	status_changed.emit(text)
