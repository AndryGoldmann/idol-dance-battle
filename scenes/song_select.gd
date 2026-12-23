extends Control
## Pick a song (built-in or imported from the phone/PC) and a difficulty.

@onready var mode_label: Label = %ModeLabel
@onready var song_list: ItemList = %SongList
@onready var info_label: Label = %InfoLabel
@onready var difficulty_option: OptionButton = %DifficultyOption
@onready var status_label: Label = %StatusLabel
@onready var start_button: Button = %StartButton
@onready var file_dialog: FileDialog = %FileDialog
@onready var delete_button: Button = %DeleteButton
@onready var message_box: MessageBox = %MessageBox
@onready var my_chart_check: CheckButton = %MyChartCheck


func _ready() -> void:
	var subtitle := tr(GameState.mode_title())
	if GameState.mode == GameState.Mode.LOCAL_BATTLE:
		subtitle = tr("%s - %d players") % [subtitle, GameState.players.size()]
	mode_label.text = subtitle
	difficulty_option.clear()
	for i in ChoreographyGenerator.DIFFICULTY_NAMES.size():
		difficulty_option.add_item(ChoreographyGenerator.DIFFICULTY_NAMES[i], i)
	difficulty_option.select(clampi(int(GameState.settings["difficulty"]), 0, 2))
	status_label.text = ""
	_refresh_list(0)
	if GameState.smoke_test:
		_smoke.call_deferred()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and not message_box.close():
		_on_back_pressed()


func _refresh_list(select_index: int) -> void:
	song_list.clear()
	for s in GameState.songs:
		var label := str(s.get("title", "?"))
		if s.get("builtin", false):
			label = "★ " + label
		song_list.add_item(label)
	if GameState.songs.is_empty():
		info_label.text = "No songs yet. Import a music file!"
		start_button.disabled = true
		delete_button.disabled = true
		return
	start_button.disabled = false
	select_index = clampi(select_index, 0, GameState.songs.size() - 1)
	song_list.select(select_index)
	_on_song_selected(select_index)


func _on_song_selected(index: int) -> void:
	var s: Dictionary = GameState.songs[index]
	delete_button.disabled = bool(s.get("builtin", false))
	var bpm := float(s.get("bpm", 0.0))
	var tempo := tr("%d BPM") % roundi(bpm) if bpm > 0.0 else tr("Tempo: auto-detect on first play")
	var duration := float(s.get("duration", 0.0))
	var length := "%d:%02d" % [int(duration / 60.0), int(duration) % 60] if duration > 0.0 else ""
	var artist := str(s.get("artist", ""))
	info_label.text = _join([artist, tempo, length])
	if bool(GameState.settings["record_video"]) and PoseService.recorder.is_supported() and not GameState.can_record_sound(s):
		info_label.text += "\n" + tr(ScreenRecorder.SILENT_NOTE)
	# Challenge codes rebuild generated charts, so own charts are offered everywhere else.
	var own := GameState.has_custom_chart(str(s.get("id", ""))) and GameState.mode != GameState.Mode.CHALLENGE
	my_chart_check.visible = own
	my_chart_check.button_pressed = own and GameState.use_custom_chart
	difficulty_option.disabled = my_chart_check.button_pressed


func _join(parts: Array) -> String:
	var kept := PackedStringArray()
	for p: Variant in parts:
		if str(p) != "":
			kept.append(str(p))
	return "  ·  ".join(kept)


func _on_import_pressed() -> void:
	var filters := PackedStringArray(["*.mp3, *.ogg, *.wav ; " + tr("Music")])
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		DisplayServer.file_dialog_show(tr("Import a song"), OS.get_system_dir(OS.SYSTEM_DIR_MUSIC), "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, _on_native_file_selected)
	else:
		file_dialog.filters = filters
		file_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_MUSIC)
		file_dialog.popup_centered_ratio(0.9)


func _on_native_file_selected(status: bool, selected_paths: PackedStringArray, _filter_index: int) -> void:
	if status and not selected_paths.is_empty():
		_import(selected_paths[0])


func _on_file_dialog_file_selected(path: String) -> void:
	_import(path)


func _import(path: String) -> void:
	status_label.text = "Importing..."
	var result := GameState.import_song(path)
	if result.has("error"):
		status_label.text = str(result["error"])
		return
	status_label.text = "Imported! The tempo is detected while you dance the first time."
	_refresh_list(GameState.songs.find(result))


func _on_delete_pressed() -> void:
	var selected := song_list.get_selected_items()
	if selected.is_empty():
		return
	var s: Dictionary = GameState.songs[selected[0]]
	if s.get("builtin", false):
		status_label.text = "Built-in songs can't be deleted."
		return
	var title := str(s.get("title", ""))
	message_box.ask(tr("Delete \"%s\"?\n\nThis removes the song and the dance you made for it from the game. Your original music file stays where it is.") % title,
		"Delete song", _delete.bind(str(s.get("id", "")), title, selected[0]))


func _delete(song_id: String, title: String, index: int) -> void:
	if GameState.delete_song(song_id):
		status_label.text = tr("\"%s\" was deleted.") % title
		_refresh_list(index)


func _on_start_pressed() -> void:
	var selected := song_list.get_selected_items()
	if selected.is_empty():
		return
	GameState.song = GameState.songs[selected[0]].duplicate()
	GameState.difficulty = difficulty_option.selected
	GameState.use_custom_chart = my_chart_check.visible and my_chart_check.button_pressed
	GameState.settings["difficulty"] = difficulty_option.selected
	GameState.save_settings()
	GameState.go(GameState.SCENE_STAGE)


func _on_back_pressed() -> void:
	if GameState.mode == GameState.Mode.LOCAL_BATTLE:
		GameState.go(GameState.SCENE_BATTLE_SETUP)
	else:
		GameState.go(GameState.SCENE_MENU)


func _smoke() -> void:
	await get_tree().create_timer(0.3).timeout
	_on_start_pressed()


func _on_my_chart_check_toggled(toggled_on: bool) -> void:
	difficulty_option.disabled = toggled_on
