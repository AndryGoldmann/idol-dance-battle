extends Control
## Title screen with a virtual idol dancing in the background.

const TIP_URL := "https://ko-fi.com/andrygoldmann"

@onready var message_box: MessageBox = %MessageBox
@onready var support_note: RichTextLabel = %SupportNote
@onready var dancer_view: SkeletonView = %DancerView
@onready var source_label: Label = %SourceLabel
@onready var version_label: Label = %VersionLabel

var _dancer: SimulatedDancer
var _t := 0.0


func _ready() -> void:
	_dancer = SimulatedDancer.new(PoseLibrary.load_default(), null, 0.95, 5)
	version_label.text = "v%s" % str(ProjectSettings.get_setting("application/config/version", "0"))
	PoseService.source_changed.connect(_on_source_changed)
	_on_source_changed(PoseService.active_name())
	support_note.text = tr("Idol Dance Battle is not sponsored. You can support Idol Dance Battle by watching ads touching the 'Watch ads' button. You can also support the project by tipping on 'https://ko-fi.com/andrygoldmann'") \
		.replace(TIP_URL, "[url]%s[/url]" % TIP_URL)
	%SoloButton.grab_focus()
	# Phones leave apps with the back gesture; a Quit button is only for desktop builds.
	%QuitButton.visible = not OS.has_feature("mobile")
	if GameState.smoke_test:
		_smoke.call_deferred()


func _process(delta: float) -> void:
	_t += delta
	dancer_view.set_frame(_dancer.update(_t, delta))


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and not message_box.close():
		get_tree().quit()


func _on_source_changed(source_name: String) -> void:
	source_label.text = tr("Pose source: %s") % tr(source_name)


func _on_solo_pressed() -> void:
	GameState.start_session(GameState.Mode.SOLO)
	GameState.go(GameState.SCENE_SONG_SELECT)


func _on_cpu_pressed() -> void:
	GameState.start_session(GameState.Mode.VS_CPU)
	GameState.go(GameState.SCENE_SONG_SELECT)


func _on_local_battle_pressed() -> void:
	GameState.start_session(GameState.Mode.LOCAL_BATTLE)
	GameState.go(GameState.SCENE_BATTLE_SETUP)


func _on_challenge_pressed() -> void:
	GameState.start_session(GameState.Mode.CHALLENGE)
	GameState.go(GameState.SCENE_BATTLE_SETUP)


func _on_dance_maker_pressed() -> void:
	GameState.go(GameState.SCENE_DANCE_MAKER)


## The only place in the game that may show an ad (tools/validate_scripts.py checks this).
func _on_watch_ads_pressed() -> void:
	if not AdService.show_ad():
		message_box.tell("Ads aren't available yet. They will appear here, and only here, once the game is approved.\n\nThank you for wanting to support us!")


func _on_support_link_clicked(_meta: Variant) -> void:
	OS.shell_open(TIP_URL)


func _on_settings_pressed() -> void:
	GameState.go(GameState.SCENE_SETTINGS)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _smoke() -> void:
	await get_tree().create_timer(0.5).timeout
	_on_cpu_pressed()
