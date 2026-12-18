class_name Conductor
extends Node
## Plays the song and provides an accurate song clock (compensating audio latency), and
## detects the tempo of songs with unknown BPM while they play.

signal tempo_detected(bpm: float, offset: float, confidence: float)
signal finished

const BUS_NAME := "Music"
const LISTEN_MIN_SECONDS := 6.0
const LISTEN_MAX_SECONDS := 16.0

var player: AudioStreamPlayer
var detector: BeatDetector
var listening := false
var user_offset := 0.0           ## Seconds; positive if the visuals feel early.
var speed := 1.0                 ## > 1 only for automated smoke tests (wall clock).
var force_wall_clock := false

var _capture: AudioEffectCapture
var _length := 0.0
var _playing := false
var _paused := false
var _finished_sent := false
var _wall_start_usec := 0
var _pause_start_usec := 0
var _paused_usec := 0
var _last_time := 0.0
var _audio_stalled := false
var _stall_time := 0.0
var _last_pos := -1.0
var _listen_start := 0.0


func _ready() -> void:
	player = AudioStreamPlayer.new()
	player.name = "MusicPlayer"
	player.bus = ensure_music_bus()
	add_child(player)
	player.finished.connect(_on_player_finished)


## Creates the "Music" bus with a capture effect (used for tempo detection) if needed.
static func ensure_music_bus() -> String:
	var idx := AudioServer.get_bus_index(BUS_NAME)
	if idx < 0:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, BUS_NAME)
		AudioServer.set_bus_send(idx, "Master")
		var capture := AudioEffectCapture.new()
		capture.buffer_length = 0.5
		AudioServer.add_bus_effect(idx, capture)
	return BUS_NAME


func setup(stream: AudioStream) -> void:
	player.stream = stream
	_length = stream.get_length() if stream != null else 0.0


func song_length() -> float:
	return _length


func play() -> void:
	_wall_start_usec = Time.get_ticks_usec()
	_paused_usec = 0
	_last_time = 0.0
	_finished_sent = false
	_playing = true
	_paused = false
	player.play()


func stop() -> void:
	_playing = false
	listening = false
	player.stop()


func set_paused(paused: bool) -> void:
	if paused == _paused or not _playing:
		return
	_paused = paused
	player.stream_paused = paused
	if paused:
		_pause_start_usec = Time.get_ticks_usec()
	else:
		_paused_usec += Time.get_ticks_usec() - _pause_start_usec


func is_paused() -> bool:
	return _paused


func song_time() -> float:
	if not _playing or _paused:
		return _last_time
	var t: float
	if force_wall_clock or _audio_stalled:
		t = (Time.get_ticks_usec() - _wall_start_usec - _paused_usec) / 1000000.0 * speed
	else:
		t = player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()
	t -= user_offset
	_last_time = maxf(t, _last_time)  # Never run backwards (mix-time jitter).
	return _last_time


func start_listening() -> void:
	var idx := AudioServer.get_bus_index(BUS_NAME)
	_capture = null
	for i in AudioServer.get_bus_effect_count(idx):
		var effect := AudioServer.get_bus_effect(idx, i)
		if effect is AudioEffectCapture:
			_capture = effect
	detector = BeatDetector.new(AudioServer.get_mix_rate())
	if _capture != null:
		_capture.clear_buffer()
	_listen_start = player.get_playback_position() if player.playing else 0.0
	listening = true


func _process(delta: float) -> void:
	if not _playing or _paused:
		return
	_check_audio_clock(delta)
	if listening:
		_listen()
	if (force_wall_clock or _audio_stalled) and not _finished_sent and _length > 0.0 and song_time() >= _length:
		_on_player_finished()


func _listen() -> void:
	if _capture != null:
		var available := _capture.get_frames_available()
		if available > 0:
			detector.push_stereo(_capture.get_buffer(available))
	var heard := detector.analyzed_seconds()
	var elapsed := song_time() - _listen_start
	if heard >= LISTEN_MIN_SECONDS or elapsed >= LISTEN_MAX_SECONDS:
		var est := detector.estimate()
		var confident := float(est["confidence"]) >= BeatDetector.CONFIDENT
		if confident or elapsed >= LISTEN_MAX_SECONDS:
			listening = false
			var bpm: float = est["bpm"]
			if bpm <= 0.0:
				bpm = 120.0  # Nothing usable heard: fall back to the most common pop tempo.
			tempo_detected.emit(bpm, _listen_start + float(est["offset"]), float(est["confidence"]))


## Some platforms (headless/dummy audio) never advance the playback position: use the wall clock.
func _check_audio_clock(delta: float) -> void:
	if force_wall_clock or _audio_stalled or not player.playing:
		return
	var pos := player.get_playback_position()
	if is_equal_approx(pos, _last_pos):
		_stall_time += delta
		if _stall_time > 0.75:
			_audio_stalled = true
			push_warning("Audio clock not advancing; using the wall clock instead.")
	else:
		_stall_time = 0.0
	_last_pos = pos


func _on_player_finished() -> void:
	if _finished_sent:
		return
	_finished_sent = true
	finished.emit()
