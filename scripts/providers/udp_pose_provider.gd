class_name UdpPoseProvider
extends PoseProvider
## Receives poses from tools/pose_bridge.py (webcam + MediaPipe on a PC), so you can develop
## and test with your real body on a computer before building the Android plugin.
## Packet: UTF-8 JSON {"t": seconds, "aspect": w/h, "p": [x, y, visibility] * 16}.

const DEFAULT_PORT := 4242

var port := DEFAULT_PORT
var bind_address := "127.0.0.1"

var _udp := PacketPeerUDP.new()
var _bound := false
var _last_packet_msec := -100000
var _received := 0


func provider_name() -> String:
	return "Webcam bridge (UDP %d)" % port


func start() -> void:
	if _bound:
		return
	var err := _udp.bind(port, bind_address)
	_bound = err == OK
	if _bound:
		_set_status("Waiting for tools/pose_bridge.py on port %d..." % port)
	else:
		_set_status("Can't listen on UDP port %d (error %d)" % [port, err])


func stop() -> void:
	_udp.close()
	_bound = false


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
