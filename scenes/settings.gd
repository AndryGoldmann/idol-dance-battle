extends Control
## Player name, pose source, camera and audio sync settings.

const CAMERA_NOTES: Array[String] = [
	"No camera image: only your skeleton is drawn.",
	"A small, faint camera image behind your skeleton.",
	"Full camera picture with a LIVE badge, so viewers can see it's really you dancing. Record with your phone's screen recorder. The game never saves or uploads the camera image.",
]

@onready var language_option: OptionButton = %LanguageOption
@onready var name_edit: LineEdit = %NameEdit
@onready var source_option: OptionButton = %SourceOption
@onready var camera_view_option: OptionButton = %CameraViewOption
@onready var camera_note: Label = %CameraNote
@onready var front_camera_check: CheckButton = %FrontCameraCheck
@onready var debug_check: CheckButton = %DebugCheck
@onready var offset_slider: HSlider = %OffsetSlider
@onready var offset_label: Label = %OffsetLabel
@onready var cpu_slider: HSlider = %CpuSlider
@onready var cpu_label: Label = %CpuLabel
@onready var card_size_label: Label = %CardSizeLabel
@onready var card_size_slider: HSlider = %CardSizeSlider
@onready var card_speed_label: Label = %CardSpeedLabel
@onready var card_speed_slider: HSlider = %CardSpeedSlider
@onready var record_check: CheckButton = %RecordCheck
@onready var status_label: Label = %StatusLabel


func _ready() -> void:
	name_edit.text = I18n.numbered(str(GameState.settings["player_name"]))
	_fill_languages()
	source_option.clear()
	for i in PoseService.SOURCE_NAMES.size():
		source_option.add_item(PoseService.SOURCE_NAMES[i], i)
	source_option.select(int(GameState.settings["pose_source"]))
	camera_view_option.clear()
	for i in PoseService.CAMERA_VIEW_NAMES.size():
		camera_view_option.add_item(PoseService.CAMERA_VIEW_NAMES[i], i)
	camera_view_option.select(PoseService.camera_view)
	camera_note.text = CAMERA_NOTES[PoseService.camera_view]
	front_camera_check.button_pressed = bool(GameState.settings["front_camera"])
	debug_check.set_pressed_no_signal(bool(GameState.settings.get("show_debug", false)))
	offset_slider.value = float(GameState.settings["audio_offset_ms"])
	cpu_slider.value = float(GameState.settings["cpu_skill"]) * 100.0
	card_size_slider.value = float(GameState.settings["card_scale"]) * 100.0
	card_speed_slider.value = float(GameState.settings["card_speed"]) * 100.0
	# The screen recorder needs the Android plugin on Android 10 or newer.
	record_check.visible = PoseService.recorder.is_supported()
	record_check.set_pressed_no_signal(bool(GameState.settings["record_video"]))
	_update_labels()
	PoseService.status_changed.connect(_on_pose_status)
	_on_pose_status(PoseService.status_text)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_on_back_pressed()


func _fill_languages() -> void:
	language_option.clear()
	language_option.add_item("Automatic")
	for lang in I18n.languages():
		language_option.add_item(str(lang["name"]))
		if str(lang["code"]) == str(GameState.settings["language"]):
			language_option.select(language_option.item_count - 1)


func _on_language_option_item_selected(index: int) -> void:
	GameState.settings["language"] = "" if index == 0 else str(I18n.languages()[index - 1]["code"])
	I18n.apply(str(GameState.settings["language"]))
	GameState.save_settings()
	# Fixed texts change by themselves; these are put together in code.
	_update_labels()
	_on_pose_status(PoseService.status_text)
	name_edit.text = I18n.numbered(str(GameState.settings["player_name"]))


func _update_labels() -> void:
	offset_label.text = tr("Audio sync: %+d ms") % int(offset_slider.value)
	cpu_label.text = tr("CPU idol skill: %d%%") % int(cpu_slider.value)
	card_size_label.text = tr("Pose card size: %d%%") % int(card_size_slider.value)
	card_speed_label.text = tr("Pose card speed: %.1fx") % (card_speed_slider.value / 100.0)


func _on_pose_status(text: String) -> void:
	status_label.text = "%s\n%s" % [tr(PoseService.active_name()), tr(text)]


func _on_name_edit_text_changed(new_text: String) -> void:
	GameState.settings["player_name"] = new_text.strip_edges() if not new_text.strip_edges().is_empty() else "Player 1"


func _on_source_option_item_selected(index: int) -> void:
	GameState.settings["pose_source"] = index
	PoseService.set_source(index)


func _on_camera_view_option_item_selected(index: int) -> void:
	PoseService.set_camera_view(index)
	GameState.settings["camera_view"] = int(PoseService.camera_view)
	camera_note.text = CAMERA_NOTES[PoseService.camera_view]


func _on_debug_check_toggled(toggled_on: bool) -> void:
	for child in PoseService.get_children():
		if child is DebugOverlay:
			(child as DebugOverlay).set_enabled(toggled_on)


func _on_front_camera_check_toggled(toggled_on: bool) -> void:
	GameState.settings["front_camera"] = toggled_on
	PoseService.android.use_front_camera = toggled_on
	if PoseService.active == PoseService.android:
		PoseService.set_source(PoseService.requested_source)


func _on_offset_slider_value_changed(value: float) -> void:
	GameState.settings["audio_offset_ms"] = int(value)
	_update_labels()


func _on_cpu_slider_value_changed(value: float) -> void:
	GameState.settings["cpu_skill"] = value / 100.0
	_update_labels()


func _on_card_size_slider_value_changed(value: float) -> void:
	GameState.settings["card_scale"] = value / 100.0
	_update_labels()


func _on_card_speed_slider_value_changed(value: float) -> void:
	GameState.settings["card_speed"] = value / 100.0
	_update_labels()


func _on_record_check_toggled(toggled_on: bool) -> void:
	GameState.settings["record_video"] = toggled_on


func _on_back_pressed() -> void:
	GameState.save_settings()
	GameState.go(GameState.SCENE_MENU)
