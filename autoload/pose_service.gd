extends Node
## Picks where body poses come from and hands out the latest smoothed pose.
##
## Auto mode: Android plugin if present -> webcam bridge (PC) as soon as it sends poses ->
## demo dancer otherwise. Scenes call get_frame() every frame.

signal source_changed(source_name: String)
signal status_changed(text: String)

enum Source { AUTO, CAMERA, UDP, DEMO }
## What the player sees of themselves: nothing, a faint small image, or the full-colour
## camera picture with a LIVE badge for recording videos (Creator mode).
enum CameraView { OFF, FAINT, CREATOR }

const SOURCE_NAMES: Array[String] = ["Auto", "Phone camera", "Webcam bridge (PC)", "Demo dancer (no camera)"]
const CAMERA_VIEW_NAMES: Array[String] = ["Off", "Faint", "Creator mode"]
const PREVIEW_WIDTHS: Array[int] = [0, 180, 480]  ## Camera image width asked for in each view.
const LIVE_MAX_AGE_MSEC := 1000  ## The camera counts as live while images are this fresh.
const LOST_AFTER_MSEC := 700
const MAX_ROLL_DEGREES := 15.0

var requested_source := Source.AUTO
var camera_view := CameraView.FAINT
var active: PoseProvider
var android: AndroidPoseProvider
var udp: UdpPoseProvider
var demo: SimulatedPoseProvider
var recorder := ScreenRecorder.new()  ## Built-in screen recorder (Android 10+).
var video := VideoImporter.new()      ## Bones and music from dance videos (Android).
var smoother := PoseSmoother.new()
var roll_offset := 0.0           ## Camera tilt measured during calibration (degrees).
var status_text := ""

var pose_rate := 0.0             ## New poses per second (for the performance overlay).

var _latest: PoseFrame
var _last_frame_msec := -100000
var _rate_count := 0
var _rate_start_msec := 0


func _ready() -> void:
	android = AndroidPoseProvider.new()
	android.name = "AndroidPose"
	udp = UdpPoseProvider.new()
	udp.name = "UdpPose"
	demo = SimulatedPoseProvider.new()
	demo.name = "DemoPose"
	for p: PoseProvider in [android, udp, demo]:
		add_child(p)
		p.status_changed.connect(_on_provider_status.bind(p))
	android.use_front_camera = bool(GameState.settings.get("front_camera", true))
	set_camera_view(int(GameState.settings.get("camera_view", CameraView.FAINT)))
	set_source(int(GameState.settings.get("pose_source", Source.AUTO)))
	add_child(DebugOverlay.new())
	add_child(recorder)
	add_child(video)


func set_source(source: int) -> void:
	requested_source = clampi(source, 0, Source.size() - 1) as Source
	for p: PoseProvider in [android, udp, demo]:
		p.stop()
	match requested_source:
		Source.CAMERA:
			_activate(android)
		Source.UDP:
			_activate(udp)
		Source.DEMO:
			_activate(demo)
		_:
			if android.is_available():
				_activate(android)
			else:
				if OS.has_feature("pc"):
					udp.start()  # Keep listening; switch over when the bridge starts sending.
				_activate(demo)


func set_camera_view(view: int) -> void:
	camera_view = clampi(view, 0, CameraView.size() - 1) as CameraView
	for p: PoseProvider in [android, udp, demo]:
		p.set_preview_width(PREVIEW_WIDTHS[camera_view])


func _activate(provider: PoseProvider) -> void:
	active = provider
	smoother.reset()
	_latest = null
	provider.start()
	source_changed.emit(provider.provider_name())


func _process(_delta: float) -> void:
	if active == null:
		return
	var frame := active.poll()
	if requested_source == Source.AUTO and active == demo and udp.is_receiving():
		_activate(udp)
		frame = udp.poll()
	var now := Time.get_ticks_msec()
	if frame != null:
		frame.timestamp = now / 1000.0  # One clock for every source.
		_latest = smoother.filter(frame)
		_last_frame_msec = now
		_rate_count += 1
	if now - _rate_start_msec >= 1000:
		pose_rate = _rate_count * 1000.0 / float(now - _rate_start_msec)
		_rate_count = 0
		_rate_start_msec = now
	if now - _last_frame_msec > LOST_AFTER_MSEC:
		_latest = null


## Milliseconds since the last new pose, or -1 if none yet.
func pose_age_msec() -> int:
	return Time.get_ticks_msec() - _last_frame_msec if _last_frame_msec > 0 else -1


func processing_ms() -> float:
	return active.processing_ms() if active != null else -1.0


## Latest smoothed pose, or null when nobody is tracked.
func get_frame() -> PoseFrame:
	return _latest


func is_demo() -> bool:
	return active == demo


func active_name() -> String:
	return active.provider_name() if active != null else "None"


## Camera image for the stage (upright, not mirrored), or null.
func preview_texture() -> Texture2D:
	if active == null or camera_view == CameraView.OFF:
		return null
	return active.get_preview_texture()


## Newest camera image for the results snapshot (memory only), or null.
func preview_image() -> Image:
	if active == null or camera_view == CameraView.OFF or is_demo():
		return null
	return active.get_preview_image()


## True while a real camera (not the demo dancer or a test picture) is sending fresh images.
func has_live_camera() -> bool:
	if active == null or is_demo() or camera_view == CameraView.OFF:
		return false
	return is_live_preview(active.preview_age_msec(), active.preview_is_synthetic())


static func is_live_preview(age_msec: int, synthetic: bool) -> bool:
	return not synthetic and age_msec >= 0 and age_msec <= LIVE_MAX_AGE_MSEC


## Demo mode follows the chart being played so the game can be tried without a camera.
func set_demo_chart(chart: Choreography, skill: float, time_source: Callable, scale := 1.0, dancer_seed := 11) -> void:
	demo.set_chart(chart, skill, time_source, scale, dancer_seed)


func clear_demo_chart() -> void:
	demo.clear_chart()


## Camera roll from frames of the player standing upright (median, clamped).
func calibrate_roll(torso_angles: PackedFloat32Array) -> float:
	if torso_angles.is_empty():
		roll_offset = 0.0
		return roll_offset
	var values := Array(torso_angles).map(func(a: float) -> float: return Body.angle_diff(a, 0.0))
	values.sort()
	roll_offset = clampf(values[values.size() >> 1], -MAX_ROLL_DEGREES, MAX_ROLL_DEGREES)
	return roll_offset


func _on_provider_status(text: String, provider: PoseProvider) -> void:
	if provider == active or provider == udp:
		status_text = text
		status_changed.emit(text)
