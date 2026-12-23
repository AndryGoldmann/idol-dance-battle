extends TestCase
## Languages, deleting songs, and the switched-off ads.


func test_every_language_translates() -> void:
	var expected := {"en": "Settings", "es": "Ajustes", "pt": "Ajustes", "zh_TW": "設定", "ja": "設定", "ko": "설정"}
	assert_eq(I18n.languages().size(), expected.size(), "six languages")
	for code: String in expected:
		I18n.apply(code)
		assert_eq(I18n.t("Settings"), expected[code], code)
		var hint := PoseMatcher.correction_hint(Body.Bone.L_UPPER_ARM, 180.0, 0.0)
		assert_true(code == "en" or I18n.t(hint) != hint, "%s: hint '%s' is translated" % [code, hint])
	I18n.apply("en")


func test_phone_language_is_recognised() -> void:
	for pair: Array in [["es_MX", "es"], ["pt_BR", "pt"], ["zh_TW", "zh_TW"], ["zh_Hant_TW", "zh_TW"], ["zh_HK", "zh_TW"],
			["zh_CN", "en"], ["ja_JP", "ja"], ["ko", "ko"], ["fr_FR", "en"], ["en-US", "en"], ["", "en"]]:
		assert_eq(I18n.match_locale(pair[0]), pair[1], "phone set to " + pair[0])


func test_default_names_are_translated_but_real_names_are_not() -> void:
	I18n.apply("es")
	assert_eq(I18n.numbered("Player 2"), "Jugador 2")
	assert_eq(I18n.numbered("My move 3"), "Mi paso 3")
	assert_eq(I18n.numbered("Player One"), "Player One")
	assert_eq(I18n.numbered("Yuna"), "Yuna")
	I18n.apply("en")
	assert_eq(I18n.numbered("Player 2"), "Player 2")


func test_asian_text_has_glyphs() -> void:
	I18n.apply("ja")
	var font := ThemeDB.get_default_theme().default_font
	assert_eq(font.fallbacks.size(), 3, "three bundled fonts")
	for c in "設定한국어繁體":
		assert_true(font.fallbacks.any(func(f: Font) -> bool: return f.has_char(c.unicode_at(0))), "glyph for " + c)
	I18n.apply("en")


func test_delete_song_removes_everything_it_made() -> void:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 8000
	var pcm := PackedByteArray()
	pcm.resize(16000)
	pcm.encode_s16(4000, 1234)
	wav.data = pcm
	wav.save_to_wav("user://delete_me.wav")
	var saved: Array[Dictionary] = GameState.songs.duplicate()
	var entry := GameState.import_song("user://delete_me.wav")
	assert_true(not entry.has("error"), str(entry.get("error", "")))
	var id := str(entry["id"])
	var chart := Choreography.new()
	chart.song_id = id
	chart.set_move(1.0, "ready")
	GameState.save_custom_chart(chart)
	GameState.song = entry
	assert_true(GameState.delete_song(id), "imported song is deleted")
	assert_true(GameState.find_song(id).is_empty(), "gone from the list")
	assert_true(not FileAccess.file_exists(str(entry["path"])), "the game's copy is gone")
	assert_true(not GameState.has_custom_chart(id), "its dance is gone")
	assert_true(FileAccess.file_exists("user://delete_me.wav"), "the player's own file stays")
	assert_true(GameState.song.is_empty(), "not selected any more")
	assert_true(not GameState.delete_song(id), "can't be deleted twice")
	assert_eq(GameState.songs.size(), saved.size(), "other songs stay")
	DirAccess.remove_absolute("user://delete_me.wav")


func test_built_in_songs_cannot_be_deleted() -> void:
	GameState.load_songs()
	var before := GameState.songs.size()
	assert_true(before > 0, "the demo song is listed")
	for s in GameState.songs.duplicate():
		if s.get("builtin", false):
			assert_true(not GameState.delete_song(str(s["id"])))
	assert_eq(GameState.songs.size(), before)


func test_ads_are_switched_off() -> void:
	assert_true(not AdService.ENABLED and not AdService.show_ad(), "no ads until the game is approved")
