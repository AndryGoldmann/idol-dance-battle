extends Control
## Title screen with a virtual idol dancing in the background.

const TIP_URL := "https://ko-fi.com/andrygoldmann"
const PRIVACY_URL := "https://github.com/AndryGoldmann/idol-dance-battle/blob/main/docs/PRIVACY_POLICY.md"

@onready var message_box: MessageBox = %MessageBox
@onready var support_note: RichTextLabel = %SupportNote
@onready var dancer_view: SkeletonView = %DancerView
@onready var source_label: Label = %SourceLabel
@onready var version_label: Label = %VersionLabel

var _ads := AdService.new()
var _dancer: SimulatedDancer
var _t := 0.0


func _ready() -> void:
	_dancer = SimulatedDancer.new(PoseLibrary.load_default(), null, 0.95, 5)
	version_label.text = "v%s" % str(ProjectSettings.get_setting("application/config/version", "0"))
	_ads.finished.connect(_on_ad_finished)
	add_child(_ads)
	PoseService.source_changed.connect(_on_source_changed)
	_on_source_changed(PoseService.active_name())
	support_note.text = tr("Idol Dance Battle is an independent game with no sponsors. Ads only play if you choose to watch one. Tips for the project are welcome at 'https://ko-fi.com/andrygoldmann'") \
		.replace(TIP_URL, "[url]%s[/url]" % TIP_URL)
	support_note.append_text("\n[url=%s]%s[/url]" % [PRIVACY_URL, tr("Privacy policy")])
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
		_ads.cancel()
		if not message_box.close():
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


## The only button in the game that leads to an ad (tools/validate_scripts.py checks this). It says
## what the player gets before anything is loaded, as Google's rules for rewarded ads require.
func _on_watch_ads_pressed() -> void:
	if not _ads.is_supported():
		message_box.tell("Ads only play in the Android version of the game.")
		return
	var offer := tr("Watch a video ad to get gold pose cards for %d dances? If you close the ad early, you don't get them. You can play everything without ads.") % AdService.REWARD_DANCES
	if GameState.gold_dances() > 0:
		offer += "\n\n" + tr("Dances with gold cards left: %d") % GameState.gold_dances()
	message_box.ask(offer, "Watch the ad", _on_ad_offer_pressed, "Ad privacy choices", _on_ad_privacy_pressed)


func _on_ad_offer_pressed() -> void:
	message_box.wait("Loading the ad...", _ads.cancel)
	_ads.show_ad()


func _on_ad_privacy_pressed() -> void:
	message_box.wait("One moment...", _ads.cancel)
	_ads.show_privacy_choices()


func _on_ad_finished(result: String) -> void:
	match result:
		"rewarded":
			message_box.tell(tr("You got gold pose cards! Dances with gold cards left: %d") % GameState.gold_dances())
		"closed":
			message_box.tell("The ad was closed early, so there are no gold cards this time.")
		"privacy_done":
			message_box.close()
		"privacy_not_needed":
			message_box.tell("There are no ad privacy choices to make where you are.")
		"privacy_unavailable":
			message_box.tell("The ad privacy choices couldn't be opened. Check your internet connection and try again.")
		_:
			message_box.tell("No ad is available right now. Check your internet connection or try again later.")


func _on_support_link_clicked(meta: Variant) -> void:
	OS.shell_open(str(meta))


func _on_settings_pressed() -> void:
	GameState.go(GameState.SCENE_SETTINGS)


func _on_quit_pressed() -> void:
	get_tree().quit()


func _smoke() -> void:
	await get_tree().create_timer(0.5).timeout
	_on_cpu_pressed()
