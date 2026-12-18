class_name ChallengeCode
extends RefCounted
## Short shareable code ("IDB-XXXX-...") that lets a friend dance EXACTLY the same chart and try
## to beat your score, with no server. Paste it in a TikTok/Shorts caption or a chat.
##
## It stores the song fingerprint, tempo, chart seed, difficulty and the score to beat.
## The checksum catches typos, but it is NOT tamper-proof: ranked and esports play need
## server-side verification (see docs/WHAT_YOU_NEED.md).

const VERSION := 1
const PREFIX := "IDB"
const ALPHABET := "0123456789ABCDEFGHJKMNPQRSTVWXYZ"  # Crockford base32 (no I, L, O, U)
const PAYLOAD_BYTES := 19


static func encode(info: Dictionary) -> String:
	var b := PackedByteArray()
	b.append(((VERSION & 0x0F) << 4) | (int(info.get("difficulty", 1)) & 0x0F))
	_write_uint(b, int(info.get("fingerprint", 0)), 4)
	_write_uint(b, clampi(int(round(float(info.get("bpm", 120.0)) * 100.0)), 0, 0xFFFF), 2)
	_write_uint(b, clampi(int(round(float(info.get("offset", 0.0)) * 1000.0)), 0, 0xFFFF), 2)
	_write_uint(b, clampi(int(ceil(float(info.get("duration", 0.0)))), 0, 0xFFFF), 2)
	_write_uint(b, int(info.get("seed", 0)) & 0xFFFF, 2)
	_write_uint(b, clampi(int(info.get("start_beat", 8)), 0, 0xFFFF), 2)
	_write_uint(b, clampi(int(info.get("score", 0)), 0, 0xFFFFFF), 3)
	b.append(Fingerprint.fnv1a32(b) & 0xFF)
	var body := _to_base32(b)
	var groups: Array[String] = [PREFIX]
	for i in range(0, body.length(), 4):
		groups.append(body.substr(i, 4))
	return "-".join(groups)


## Returns { ok: bool, error: String, ...the fields passed to encode() }.
static func decode(code: String) -> Dictionary:
	var clean := code.strip_edges().to_upper().replace("-", "").replace(" ", "")
	if clean.begins_with(PREFIX):
		clean = clean.substr(PREFIX.length())
	clean = clean.replace("O", "0").replace("I", "1").replace("L", "1")
	var b := _from_base32(clean)
	if b.size() != PAYLOAD_BYTES:
		return {"ok": false, "error": "That code is the wrong length"}
	var payload := b.slice(0, PAYLOAD_BYTES - 1)
	if (Fingerprint.fnv1a32(payload) & 0xFF) != b[PAYLOAD_BYTES - 1]:
		return {"ok": false, "error": "That code has a typo (checksum failed)"}
	if (b[0] >> 4) != VERSION:
		return {"ok": false, "error": "That code is from a different game version"}
	return {
		"ok": true,
		"error": "",
		"difficulty": b[0] & 0x0F,
		"fingerprint": _read_uint(b, 1, 4),
		"bpm": _read_uint(b, 5, 2) / 100.0,
		"offset": _read_uint(b, 7, 2) / 1000.0,
		"duration": float(_read_uint(b, 9, 2)),
		"seed": _read_uint(b, 11, 2),
		"start_beat": _read_uint(b, 13, 2),
		"score": _read_uint(b, 15, 3),
	}


static func _write_uint(b: PackedByteArray, value: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		b.append((value >> (8 * i)) & 0xFF)


static func _read_uint(b: PackedByteArray, start: int, count: int) -> int:
	var v := 0
	for i in count:
		v = (v << 8) | b[start + i]
	return v


static func _to_base32(bytes: PackedByteArray) -> String:
	var out := ""
	var buffer := 0
	var bits := 0
	for byte in bytes:
		buffer = ((buffer << 8) | byte) & 0xFFFF
		bits += 8
		while bits >= 5:
			bits -= 5
			out += ALPHABET[(buffer >> bits) & 31]
	if bits > 0:
		out += ALPHABET[(buffer << (5 - bits)) & 31]
	return out


static func _from_base32(text: String) -> PackedByteArray:
	var out := PackedByteArray()
	var buffer := 0
	var bits := 0
	for ch in text:
		var v := ALPHABET.find(ch)
		if v < 0:
			return PackedByteArray()
		buffer = ((buffer << 5) | v) & 0xFFFF
		bits += 5
		if bits >= 8:
			bits -= 8
			out.append((buffer >> bits) & 0xFF)
	return out
