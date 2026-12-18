class_name AndroidPoseProvider
extends PoseProvider
## Body tracking on Android through the "IdolPose" plugin (CameraX + MediaPipe Pose Landmarker,
## see android_plugin/). The plugin runs the camera and the ML model on its own threads; this
## class just polls the newest pose packet, so the game never blocks on the camera.

const SINGLETON := "IdolPose"
const CAMERA_PERMISSION := "android.permission.CAMERA"

var use_front_camera := true
var want_preview := true

var _plugin: Object
var _running := false
var _last_timestamp := -1.0
var _preview_id := -1
var _preview_tex: ImageTexture


func provider_name() -> String:
	return "Phone camera"


func is_available() -> bool:
	return Engine.has_singleton(SINGLETON)


func start() -> void:
	if not is_available():
		_set_status("Pose plugin not found. Build android_plugin and export with Gradle (see README).")
		return
	_plugin = Engine.get_singleton(SINGLETON)
	if _plugin.has_signal("tracking_status") and not _plugin.is_connected("tracking_status", _on_plugin_status):
		_plugin.connect("tracking_status", _on_plugin_status)
	if OS.get_name() == "Android" and not OS.get_granted_permissions().has(CAMERA_PERMISSION):
		if not get_tree().on_request_permissions_result.is_connected(_on_permission_result):
			get_tree().on_request_permissions_result.connect(_on_permission_result)
		_set_status("Please allow camera access")
		if not OS.request_permission(CAMERA_PERMISSION):
			return
	_begin()


func _on_permission_result(permission: String, granted: bool) -> void:
	if permission != CAMERA_PERMISSION:
		return
	if granted:
		_begin()
	else:
		_set_status("Camera permission denied. Enable it in Android Settings > Apps > Idol Dance Battle.")


func _begin() -> void:
	if _running:
		return
	_plugin.call("startTracking", use_front_camera, want_preview)
	_running = true
	_set_status("Starting camera...")


func stop() -> void:
	if _plugin != null and _running:
		_plugin.call("stopTracking")
	_running = false


func poll() -> PoseFrame:
	if not _running:
		return null
	var packet: PackedFloat32Array = _plugin.call("getLatestPose")
	if packet.size() != Body.PACKET_SIZE or packet[0] == _last_timestamp:
		return null
	_last_timestamp = packet[0]
	return PoseFrame.from_packet(packet)


func processing_ms() -> float:
	if not _running:
		return -1.0
	return float(_plugin.call("getProcessingMillis"))


func get_preview_texture() -> Texture2D:
	if not _running or not want_preview:
		return null
	var id: int = _plugin.call("getPreviewFrameId")
	if id == _preview_id:
		return _preview_tex
	_preview_id = id
	var dims: PackedInt32Array = _plugin.call("getPreviewSize")
	var data: PackedByteArray = _plugin.call("getPreviewFrame")
	if dims.size() != 2 or dims[0] <= 0 or data.size() != dims[0] * dims[1] * 3:
		return _preview_tex
	var img := Image.create_from_data(dims[0], dims[1], false, Image.FORMAT_RGB8, data)
	if _preview_tex == null or Vector2i(_preview_tex.get_size()) != Vector2i(dims[0], dims[1]):
		_preview_tex = ImageTexture.create_from_image(img)
	else:
		_preview_tex.update(img)
	return _preview_tex


func _on_plugin_status(message: String) -> void:
	_set_status(message)
