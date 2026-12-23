@tool
extends Node
## Downloads the songs in data/songs.json that have a "download" address into the project.
##
## Otomusu's terms allow its music inside a game but not sharing the files themselves, so they are
## not in the Git repository. Whoever builds the game gets them from Otomusu with this.

const SONGS := "res://data/songs.json"
const MAX_BYTES := 20 * 1024 * 1024

## For networks that need them (tests); not used in the editor.
var proxy_host := ""
var proxy_port := 0
var tls: TLSOptions


static func missing_songs(songs_path := SONGS) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var list: Variant = JSON.parse_string(FileAccess.get_file_as_string(songs_path))
	if typeof(list) != TYPE_ARRAY:
		return out
	for s: Variant in list:
		if typeof(s) == TYPE_DICTIONARY and s.has("download") and not FileAccess.file_exists(str(s["path"])):
			out.append(s)
	return out


## Returns a message for the person building the game.
func run(songs_path := SONGS) -> String:
	var songs := missing_songs(songs_path)
	if songs.is_empty():
		return "All the songs are already in the project."
	var lines := PackedStringArray()
	for song in songs:
		var problem := await _get_song(song)
		lines.append("%s: %s" % [song["title"], "downloaded" if problem == "" else problem])
	return "\n".join(lines)


func _get_song(song: Dictionary) -> String:
	var request := HTTPRequest.new()
	request.body_size_limit = MAX_BYTES
	request.timeout = 120.0
	add_child(request)
	if proxy_host != "":
		request.set_https_proxy(proxy_host, proxy_port)
	if tls != null:
		request.set_tls_options(tls)
	if request.request(str(song["download"])) != OK:
		request.queue_free()
		return "could not start the download"
	var answer: Array = await request.request_completed
	request.queue_free()
	var body: PackedByteArray = answer[3]
	if answer[0] != HTTPRequest.RESULT_SUCCESS or answer[1] != 200:
		return "download failed (result %d, HTTP %d). Check the internet connection" % [answer[0], answer[1]]
	return save_song(song, body)


## The beat times in songs.json fit one exact file, so a changed one is refused.
static func save_song(song: Dictionary, body: PackedByteArray) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	if not body.is_empty():
		hash.update(body)
	if hash.finish().hex_encode() != str(song["sha256"]):
		return "the file on the website has changed, so the dance timing may be wrong. You can still import it inside the game"
	var path := str(song["path"])
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "could not save %s" % path
	file.store_buffer(body)
	return ""
