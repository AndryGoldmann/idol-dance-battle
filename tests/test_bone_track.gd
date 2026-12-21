extends TestCase
## Recorded dances: cleaning, pose cards, dance files, and importing music.

const TMP := "user://test_import"

var lib := PoseLibrary.load_default()


func _dance(seconds := 20.0, bpm := 120.0) -> BoneTrack:
	var chart := ChoreographyGenerator.generate(lib, bpm, 0.0, seconds, 1, 5, 4, "song_a", "A")
	var dancer := SimulatedDancer.new(lib, chart, 1.0, 5)
	var t := BoneTrack.new()
	for i in int(seconds * BoneTrack.FPS):
		var time := i / BoneTrack.FPS
		t.append(dancer.update(time, 1.0 / BoneTrack.FPS), time)
	t.song_id = "song_a"
	t.bpm = bpm
	return t


func _chart(id := "song_a", bpm := 120.0) -> Choreography:
	var c := Choreography.new()
	c.song_id = id
	c.bpm = bpm
	c.duration = 20.0
	c.custom = true
	return c


func _max_difference(a: BoneTrack, b: BoneTrack) -> float:
	var worst := 0.0
	for i in a.frame_count():
		for j in Body.JOINT_COUNT:
			worst = maxf(worst, a.frame(i).points[j].distance_to(b.frame(i).points[j]))
	return worst


func test_cards_match_the_dance_they_came_from() -> void:
	var t := _dance()
	var c := _chart()
	assert_true(t.fill_chart(c, 2.0) >= 5, "a 20 s dance gives several cards")
	assert_true(c.custom_poses.size() <= c.moves.size(), "repeated poses share a card")
	GameState.register_custom_poses(lib, c)
	for m in c.moves:
		var pose := lib.get_pose(str(m["pose"]))
		var angles := t.frame_at(float(m["time"])).bone_angles()
		for b in Body.BONE_COUNT:
			if pose["mask"][b] == 1 and Body.BONE_WEIGHT[b] >= 0.8:
				assert_true(absf(Body.angle_diff(angles[b], pose["angles"][b])) <= 40.0, "card at %.1f s looks like the dancer" % m["time"])


func test_cleaning_repairs_glitches() -> void:
	var good := _dance(6.0)
	good.clean()
	var bad := BoneTrack.new()
	bad.data = good.data.duplicate()
	for i in range(30, 33):  # Left and right mixed up for three frames.
		var f := bad.frame(i)
		BoneTrack.swap_sides(f)
		bad._store(i, f)
	var spike := bad.frame(50)  # One wrist jumps away for one frame.
	spike.points[Body.Joint.L_WRIST] += Vector2(0.4, -0.3)
	bad._store(50, spike)
	assert_true(_max_difference(good, bad) > 0.1, "the test really breaks the track")
	bad.clean()
	assert_true(_max_difference(good, bad) < 0.08, "glitches repaired (off by %.3f)" % _max_difference(good, bad))


func test_broken_frames_are_skipped() -> void:
	var good := _dance(2.0)
	var data := good.data.duplicate()
	data[5 * Body.PACKET_SIZE] = NAN
	data[7 * Body.PACKET_SIZE + 4] = INF
	var t := BoneTrack.from_packets(data)
	assert_eq(t.frame_count(), good.frame_count() - 1, "frame without a time is dropped")
	for v in t.data:
		if not is_finite(v):
			assert_true(false, "a broken number got through")
			return


func test_mirror_twice_is_the_same_dance() -> void:
	var t := _dance(2.0)
	var m := BoneTrack.new()
	m.data = t.data.duplicate()
	m.mirror()
	assert_true(_max_difference(t, m) > 0.05, "mirroring changes the dance")
	m.mirror()
	assert_near(_max_difference(t, m), 0.0, 0.0005)


func test_other_song_follows_the_beat() -> void:
	var t := _dance()
	assert_near(t.track_time(_chart(), 7.0), 7.0, 0.0001, "same song plays 1:1")
	var fast := _chart("song_b", 150.0)
	fast.offset = 1.0
	assert_near(t.track_time(fast, fast.time_of_beat(10.0)), 5.0, 0.0001, "beat 10 stays beat 10")


func test_dance_file_round_trip_onto_another_song() -> void:
	var c := _chart()
	c.title = "My dance/1"
	c.track = _dance()
	c.track.fill_chart(c, 2.0)
	var text := DanceFile.export_text(c)
	var back := DanceFile.import_text(text, lib)
	assert_true(not back.has("error"), str(back.get("error", "")))
	assert_eq(back["track"].frame_count(), c.track.frame_count(), "all bone frames survive")
	assert_true(_max_difference(c.track, back["track"]) < 0.001, "bones survive")
	var target := _chart("song_b", 150.0)
	DanceFile.apply(back, target, true)
	assert_eq(target.song_id, "song_b", "stays on the song you chose")
	assert_near(target.bpm, 150.0, 0.001, "keeps that song's tempo")
	assert_eq(target.moves.size(), c.moves.size())
	assert_near(float(target.moves[1]["time"]), target.time_of_beat(float(c.moves[1]["beat"])), 0.0001, "moves land on its beats")
	assert_true(DanceFile.file_name(c.title).ends_with(".dance.json") and not DanceFile.file_name(c.title).contains("/"))


func test_bad_dance_files_are_refused() -> void:
	for text: String in ["", "[]", "{", "{\"format\":\"x\"}", "{\"format\":\"idol-dance\",\"version\":1}",
			"{\"format\":\"idol-dance\",\"version\":99,\"chart\":{}}",
			"{\"format\":\"idol-dance\",\"version\":1,\"track\":{\"frames\":[[1,2],null,\"x\"]}}"]:
		assert_true(DanceFile.import_text(text, lib).has("error"), "refused: " + text)
	# Nonsense inside a valid file is left out, and the game's own poses can't be replaced.
	var nasty := {"format": "idol-dance", "version": 1, "chart": {"bpm": "fast", "moves": [
			{"beat": 1, "pose": "star_t"}, {"beat": -4, "pose": "star_t"}, {"beat": 2, "pose": "nope"}, 7,
			{"beat": 1, "pose": "ready"}],
		"custom_poses": [{"id": "star_t", "angles": "x", "mask": []}, null]}}
	var r := DanceFile.import_text(JSON.stringify(nasty), lib)
	assert_true(not r.has("error"))
	assert_eq(r["chart"].moves.size(), 1, "only the valid move is kept")


func test_saved_chart_keeps_its_bones() -> void:
	var c := _chart("test_bones_song")
	c.track = _dance(4.0)
	c.track.fill_chart(c, 2.0)
	assert_true(GameState.save_custom_chart(c))
	var back := GameState.load_custom_chart("test_bones_song")
	assert_true(back != null and back.track != null, "track is loaded with the chart")
	if back != null and back.track != null:
		assert_eq(back.track.data, c.track.data)
	GameState.delete_custom_chart("test_bones_song")
	assert_true(not FileAccess.file_exists(GameState.track_path("test_bones_song")), "deleted with the chart")


func test_music_type_comes_from_the_content() -> void:
	var pad := PackedByteArray()
	pad.resize(16)
	assert_eq(GameState.audio_type("OggS".to_ascii_buffer() + pad), "ogg")
	assert_eq(GameState.audio_type("ID3".to_ascii_buffer() + pad), "mp3")
	assert_eq(GameState.audio_type("RIFF0000WAVE".to_ascii_buffer() + pad), "wav")
	assert_eq(GameState.audio_type(PackedByteArray([0xFF, 0xFB]) + pad), "mp3")
	assert_eq(GameState.audio_type("<html>".to_ascii_buffer() + pad), "")
	assert_eq(GameState.song_title("content://media/external/audio/media/1000012345"), "My song")
	assert_eq(GameState.song_title("content://x/document/primary%3AMusic%2FMy_Song.mp3"), "My Song")
	assert_eq(GameState.song_title("content://x/document/audio%3A12", "Best_Hit.mp3"), "Best Hit")


func test_wav_tempo_and_video_result() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)
	var rate := 22050
	var pcm := PackedByteArray()
	pcm.resize(rate * 18 * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	for beat in 36:  # 120 BPM clicks.
		for i in 1200:
			pcm.encode_s16((int(beat * 0.5 * rate) + i) * 2, int(rng.randf_range(-1, 1) * 24000.0 * (1.0 - i / 1200.0)))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = pcm
	wav.save_to_wav(TMP + "/clicks.wav")
	var tempo := GameState.detect_wav_tempo(TMP + "/clicks.wav")
	assert_near(float(tempo.get("bpm", 0.0)), 120.0, 1.5, "tempo of a video's music")
	assert_eq(GameState.detect_wav_tempo(TMP + "/missing.wav"), {})
	# What the Android plugin leaves behind after reading a video.
	var bones := FileAccess.open(TMP + "/bones.bin", FileAccess.WRITE)
	bones.store_buffer(_dance(3.0).data.to_byte_array())
	bones.close()
	var path := ProjectSettings.globalize_path(TMP + "/bones.bin")
	var r := VideoImporter.read_result(JSON.stringify({"bones": path, "music": "", "frames": 45}))
	assert_true(not r.has("error") and r["track"].frame_count() == 45, "bones are read back")
	assert_true(VideoImporter.read_result(JSON.stringify({"bones": path + "x"})).has("error"), "no dancer is reported")
	assert_true(VideoImporter.read_result("oops").has("error"))
	for f in DirAccess.get_files_at(TMP):
		DirAccess.remove_absolute(TMP.path_join(f))
	DirAccess.remove_absolute(TMP)


func test_notch_margins() -> void:
	var i := SafeArea.insets_for(Rect2i(0, 90, 1080, 2190), Vector2i(1080, 2340), Vector2(720, 1560))
	assert_near(i.y, 60.0, 0.01, "camera hole at the top")
	assert_near(i.w, 40.0, 0.01, "gesture bar at the bottom")
	assert_eq(SafeArea.insets_for(Rect2i(), Vector2i(1080, 2340), Vector2(720, 1560)), Vector4.ZERO)
