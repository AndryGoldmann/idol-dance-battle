extends TestCase
## Songs that are downloaded into the project instead of being in the repository.

const SongDownloader := preload("res://addons/idol_pose/song_downloader.gd")


func test_only_songs_with_a_file_are_listed() -> void:
	GameState.load_songs()
	var data: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/songs.json"))
	assert_eq(data.size(), 8)
	for s: Dictionary in data:
		var listed := not GameState.find_song(str(s["id"])).is_empty()
		assert_eq(listed, ResourceLoader.exists(str(s["path"])), str(s["title"]))
		if listed:
			assert_true(GameState.load_stream(s) != null, "%s plays" % s["title"])


func test_downloaded_song_is_checked_before_saving() -> void:
	var body := "music".to_utf8_buffer()
	var song := {"path": "user://otomusu_test/a.mp3", "sha256": "music".sha256_text()}
	assert_true(SongDownloader.save_song(song, "other".to_utf8_buffer()) != "", "a changed file is refused")
	assert_true(SongDownloader.save_song(song, PackedByteArray()) != "", "an empty file is refused")
	assert_true(not FileAccess.file_exists(str(song["path"])))
	assert_eq(SongDownloader.save_song(song, body), "")
	assert_true(FileAccess.file_exists(str(song["path"])))
	DirAccess.remove_absolute(str(song["path"]))
	DirAccess.remove_absolute("user://otomusu_test")
