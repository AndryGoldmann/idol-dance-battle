extends Control
## Title screen with a virtual idol dancing in the background.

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
	%SoloButton.grab_focus()
	# Phones leave apps with the back gesture; a Quit button is only for desktop builds.
	%QuitButton.visible = not OS.has_feature("mobile")
	if GameState.smoke_test:
		_smoke.call_deferred()


func _process(delta: float) -> void:
	_t += delta
	dancer_view.set_frame(_dancer.update(_t, delta))


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		get_tree().quit()


func _on_source_changed(source_name: String) -> void:
	source_label.text = "Pose source: %s" % source_name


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


func _on_settings_pressed() -> void:
	GameState.go(GameState.SCENE_SETTINGS)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _smoke() -> void:
	await get_tree().create_timer(0.5).timeout
	_on_cpu_pressed()
