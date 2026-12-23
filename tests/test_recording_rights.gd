extends TestCase
## Recordings only contain music with cleared rights: the sound of cleared built-in songs.


## Stands in for the Android plugin and answers when the test says so.
class FakePlugin:
	extends RefCounted
	var started: Array = []
	var stops := 0

	func isRecorderSupported() -> bool:
		return true

	func startRecording(video: String, with_audio: bool) -> void:
		started.append([video, with_audio])

	func stopRecording() -> void:
		stops += 1


func _built_in() -> Dictionary:
	GameState.load_songs()
	return GameState.find_song("demo_neon_hearts")


## A song entry like the ones GameState.import_song() makes.
func _imported() -> Dictionary:
	return {"id": "file_00000001", "title": "Famous hit", "path": "user://songs/00000001.mp3", "builtin": false}


## Opens a scene with a fake plugin as recorder, then puts everything back.
func _with_scene(path: String, plugin: FakePlugin, check: Callable) -> void:
	var recorder := PoseService.recorder
	var saved := [recorder._plugin, GameState.settings["record_video"], GameState.song, GameState.last_results]
	recorder._plugin = plugin
	GameState.settings["record_video"] = true
	var scene: Node = (load(path) as PackedScene).instantiate()
	check.call(scene)
	scene.free()
	recorder._plugin = saved[0]
	recorder.recording = false
	GameState.settings["record_video"] = saved[1]
	GameState.song = saved[2]
	GameState.last_results = saved[3]


func _root() -> Node:
	return GameState.get_tree().root


func test_only_cleared_built_in_songs_keep_their_sound() -> void:
	assert_true(GameState.can_record_sound(_built_in()), "Neon Hearts")
	assert_true(not GameState.can_record_sound(_imported()), "an imported song")
	assert_true(not GameState.can_record_sound({}), "no song")
	assert_true(not GameState.can_record_sound({"builtin": true}), "a built-in song nobody cleared")
	var claimed := _imported()
	claimed["record_sound"] = true
	assert_true(not GameState.can_record_sound(claimed), "an imported song can't clear itself")


func test_edited_song_list_does_not_clear_an_import() -> void:
	var backup := FileAccess.get_file_as_bytes(GameState.SONGS_PATH)
	var had_list := FileAccess.file_exists(GameState.SONGS_PATH)
	var f := FileAccess.open(GameState.SONGS_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify([{"id": "x", "path": "res://data/songs.json", "builtin": true, "record_sound": true}]))
	f.close()
	GameState.load_songs()
	var entry := GameState.find_song("x")
	assert_true(not entry.is_empty() and not GameState.can_record_sound(entry), "still an import")
	if had_list:
		f = FileAccess.open(GameState.SONGS_PATH, FileAccess.WRITE)
		f.store_buffer(backup)
		f.close()
	else:
		DirAccess.remove_absolute(GameState.SONGS_PATH)
	GameState.load_songs()


func test_stage_records_imported_songs_without_sound() -> void:
	var cleared := _built_in()
	# Same playable file, but imported by the player.
	var imported := cleared.duplicate()
	imported["builtin"] = false
	for pair: Array in [[cleared, true], [imported, false]]:
		var plugin := FakePlugin.new()
		_with_scene("res://scenes/dance_stage.tscn", plugin, func(stage: Node) -> void:
			GameState.song = pair[0].duplicate()
			_root().add_child(stage))
		assert_eq(plugin.started.size(), 1, "one recording")
		if plugin.started.size() == 1:
			assert_eq(plugin.started[0][1], pair[1], "sound, built-in = %s" % pair[1])


func test_leaving_before_android_answers_stops_the_recording() -> void:
	var recorder := ScreenRecorder.new()
	var plugin := FakePlugin.new()
	recorder._plugin = plugin
	assert_true(recorder.start("Neon Hearts", true))
	recorder.stop()
	assert_eq(plugin.stops, 0, "nothing to stop yet")
	recorder._on_status("recording", "")
	assert_eq(plugin.stops, 1, "stopped as soon as it starts")
	recorder._on_status("saved", "Movies/x.mp4")
	assert_true(recorder.start("Neon Hearts", true))
	recorder._on_status("recording", "")
	assert_eq(plugin.stops, 1, "a wanted recording goes on")
	recorder.free()


func test_player_is_told_why_the_video_is_silent() -> void:
	I18n.apply("en")
	var note := ScreenRecorder.SILENT_NOTE
	var cleared := _built_in()
	_with_scene("res://scenes/song_select.tscn", FakePlugin.new(), func(select: Node) -> void:
		_root().add_child(select)
		var info: Label = select.get_node("%InfoLabel")
		assert_true(not info.text.contains(note), "cleared song: no note")
		GameState.songs.append(_imported())
		select.call("_on_song_selected", GameState.songs.size() - 1)
		assert_true(info.text.contains(note), "imported song: note before dancing"))
	GameState.load_songs()
	for sound: bool in [true, false]:
		_with_scene("res://scenes/results.tscn", FakePlugin.new(), func(results: Node) -> void:
			GameState.song = cleared.duplicate()
			GameState.last_results = {"letter": "A", "score": 1, "ratio": 0.9, "counts": [1, 0, 0, 0], "max_combo": 1,
				"moves": 1, "weakest_limb": -1, "limb_averages": PackedFloat32Array()}
			_root().add_child(results)
			PoseService.recorder.with_sound = sound
			PoseService.recorder._on_status("saved", "Movies/Idol Dance Battle/x.mp4")
			var label: Label = results.get_node("%VideoLabel")
			assert_eq(label.text.contains(note), not sound, "results note, sound = %s" % sound))


func test_from_video_is_switched_off() -> void:
	assert_true(not VideoImporter.ENABLED, "off until video music is licensed")
	var importer := VideoImporter.new()
	importer._plugin = FakePlugin.new()
	assert_true(not importer.start("dance.mp4"), "nothing is read")
	importer.free()
	var maker: Node = (load("res://scenes/dance_maker.tscn") as PackedScene).instantiate()
	_root().add_child(maker)
	assert_true(not (maker.get_node("%VideoButton") as Button).visible, "no button")
	maker.free()
