class_name PoseProvider
extends Node
## Base class for anything that produces body poses (phone camera, webcam bridge, simulator).
## PoseService owns the providers and calls poll() every frame.

signal status_changed(text: String)

var status_text := ""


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


## Optional camera image to show behind the skeleton.
func get_preview_texture() -> Texture2D:
	return null


func _set_status(text: String) -> void:
	status_text = text
	status_changed.emit(text)
