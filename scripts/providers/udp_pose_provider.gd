class_name UdpPoseProvider
extends PoseProvider
## Receives poses from tools/pose_bridge.py (webcam + MediaPipe on a PC), so you can develop
## and test with your real body on a computer before building the Android plugin.
## Packet: UTF-8 JSON {"t": seconds, "aspect": w/h, "p": [x, y, visibility] * 16}.
## Camera images (for the camera view) arrive on a second port, one JPEG per datagram,
## after a 5-byte header: "IDBC" + flags (bit 0 = generated test picture, not a real camera).

const DEFAULT_PORT := 4242
const DEFAULT_PREVIEW_PORT := 4243
const PREVIEW_MAGIC := "IDBC"
const PREVIEW_HEADER := 5
const FLAG_SYNTHETIC := 1
const PREVIEW_BUFFER := 1 << 20  # Room for several ~60 KB images between two game frames.

var port := DEFAULT_PORT
var preview_port := DEFAULT_PREVIEW_PORT
var bind_address := "127.0.0.1"

var _udp := PacketPeerUDP.new()
var _preview_udp := PacketPeerUDP.new()
var _bound := false
var _preview_bound := false
var _last_packet_msec := -100000
var _received := 0


func provider_name() -> String:
	return tr("Webcam bridge (UDP %d)") % port


func start() -> void:
	if _bound:
		return
	var err := _udp.bind(port, bind_address)
	_bound = err == OK
	if _bound:
		_set_status(tr("Waiting for tools/pose_bridge.py on port %d...") % port)
	else:
		_set_status(tr("Can't listen on UDP port %d (error %d)") % [port, err])
	_update_preview_socket()


func set_preview_width(width: int) -> void:
	super(width)
	_update_preview_socket()


## Listens for camera images only while the game wants them, so none pile up unread.
func _update_preview_socket() -> void:
	var want := _bound and preview_width > 0
	if want and not _preview_bound:
		_preview_bound = _preview_udp.bind(preview_port, bind_address, PREVIEW_BUFFER) == OK
	elif not want and _preview_bound:
		_preview_udp.close()
		_preview_bound = false
		_clear_preview()


func stop() -> void:
	_udp.close()
	_preview_udp.close()
	_bound = false
	_preview_bound = false
	_clear_preview()


func is_receiving() -> bool:
	return _bound and Time.get_ticks_msec() - _last_packet_msec < 1500


func has_ever_received() -> bool:
	return _received > 0


func poll() -> PoseFrame:
	if not _bound:
		return null
	var latest: PoseFrame = null
	while _udp.get_available_packet_count() > 0:
		var frame := parse_packet(_udp.get_packet())
		if frame != null:
			latest = frame
	if latest != null:
		if _received == 0:
			_set_status("Receiving poses from the webcam bridge")
		_received += 1
		_last_packet_msec = Time.get_ticks_msec()
	return latest


func _fetch_preview() -> void:
	if not _preview_bound:
		return
	var newest := PackedByteArray()
	while _preview_udp.get_available_packet_count() > 0:
		newest = _preview_udp.get_packet()  # Only the newest image is decoded.
	if newest.is_empty():
		return
	var synthetic := preview_is_synthetic_packet(newest)
	var img := parse_preview_packet(newest)
	if img != null:
		_set_preview_image(img, synthetic)


## Decodes a camera image datagram, or returns null if it isn't one.
static func parse_preview_packet(bytes: PackedByteArray) -> Image:
	if bytes.size() <= PREVIEW_HEADER or bytes.slice(0, 4).get_string_from_ascii() != PREVIEW_MAGIC:
		return null
	var img := Image.new()
	if img.load_jpg_from_buffer(bytes.slice(PREVIEW_HEADER)) != OK or img.is_empty():
		return null
	return img


static func preview_is_synthetic_packet(bytes: PackedByteArray) -> bool:
	return bytes.size() > PREVIEW_HEADER and (bytes[4] & FLAG_SYNTHETIC) != 0


static func parse_packet(bytes: PackedByteArray) -> PoseFrame:
	var data: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return null
	var points: Variant = data.get("p", [])
	if typeof(points) != TYPE_ARRAY or (points as Array).size() != Body.JOINT_COUNT * 3:
		return null
	var packet := PackedFloat32Array([float(data.get("t", 0.0)), float(data.get("aspect", 1.0))])
	for v: Variant in points:
		packet.append(float(v))
	return PoseFrame.from_packet(packet)
