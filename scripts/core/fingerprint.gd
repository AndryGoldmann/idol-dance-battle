class_name Fingerprint
extends RefCounted
## Stable hashes that give the same result on every platform and Godot version
## (used for song identity, chart seeds and challenge codes).

const FNV_OFFSET := 2166136261
const FNV_PRIME := 16777619
const SAMPLE_BYTES := 65536


static func fnv1a32(bytes: PackedByteArray, h := FNV_OFFSET) -> int:
	for b in bytes:
		h = ((h ^ b) * FNV_PRIME) & 0xFFFFFFFF
	return h


## Identifies a song file by its size plus its first and last 64 KB. Two players with the
## same MP3 get the same fingerprint, even if the file names differ.
static func of_file(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var size := f.get_length()
	var h := fnv1a32(str(size).to_utf8_buffer())
	h = fnv1a32(f.get_buffer(mini(SAMPLE_BYTES, size)), h)
	if size > SAMPLE_BYTES * 2:
		f.seek(size - SAMPLE_BYTES)
		h = fnv1a32(f.get_buffer(SAMPLE_BYTES), h)
	return h


## Same result as of_file() for the same content.
static func of_bytes(bytes: PackedByteArray) -> int:
	var size := bytes.size()
	var h := fnv1a32(str(size).to_utf8_buffer())
	h = fnv1a32(bytes.slice(0, mini(SAMPLE_BYTES, size)), h)
	if size > SAMPLE_BYTES * 2:
		h = fnv1a32(bytes.slice(size - SAMPLE_BYTES), h)
	return h


static func of_string(text: String) -> int:
	return fnv1a32(text.to_utf8_buffer())
