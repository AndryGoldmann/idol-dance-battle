extends TestCase
## The Watch Ads button: an ad only after the player agrees, and gold pose cards only for a full ad.


## Stands in for the Android plugin and answers when the test says so.
class FakePlugin:
	extends RefCounted
	signal ad_status(state: String, detail: String)
	var calls: Array[String] = []

	func showRewardedAd() -> void:
		calls.append("show")

	func showAdPrivacyChoices() -> void:
		calls.append("privacy")

	func cancelAd() -> void:
		calls.append("cancel")


## Opens the main menu with a fake plugin (or none), then puts everything back.
func _with_menu(plugin: FakePlugin, check: Callable) -> void:
	var saved: int = GameState.settings["gold_dances"]
	GameState.settings["gold_dances"] = 0
	var menu: Control = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	menu._ads._plugin = plugin
	GameState.add_child(menu)
	check.call(menu, menu.get_node("%MessageBox"))
	menu.free()
	GameState.settings["gold_dances"] = saved
	GameState.save_settings()


func test_no_ad_before_the_player_agrees() -> void:
	var plugin := FakePlugin.new()
	_with_menu(plugin, func(menu: Control, box: MessageBox) -> void:
		assert_eq(plugin.calls, [] as Array[String], "opening the menu contacts nobody")
		menu._on_watch_ads_pressed()
		assert_true(box.visible and box._label.text.contains("gold pose cards for %d dances" % AdService.REWARD_DANCES), "the offer names the reward")
		assert_eq(plugin.calls, [] as Array[String], "the offer alone loads nothing")
		box._on_cancel_pressed()
		assert_eq(plugin.calls, [] as Array[String], "Cancel loads nothing")
		menu._on_watch_ads_pressed()
		box._on_ok_pressed()
		assert_eq(plugin.calls, ["show"] as Array[String], "one ad after agreeing"))


func test_full_ad_gives_gold_cards_once() -> void:
	var plugin := FakePlugin.new()
	_with_menu(plugin, func(menu: Control, box: MessageBox) -> void:
		menu._on_ad_offer_pressed()
		plugin.ad_status.emit("rewarded", "")
		plugin.ad_status.emit("rewarded", "")
		plugin.ad_status.emit("closed", "")
		assert_eq(GameState.gold_dances(), AdService.REWARD_DANCES, "one reward per ad")
		assert_true(box._label.text.contains("You got gold pose cards"), "the player is told")
		menu._on_ad_offer_pressed()
		plugin.ad_status.emit("closed", "")
		plugin.ad_status.emit("rewarded", "")
		assert_eq(GameState.gold_dances(), 2 * AdService.REWARD_DANCES, "a reward that arrives after closing still counts"))


func test_no_reward_without_a_full_ad() -> void:
	var plugin := FakePlugin.new()
	_with_menu(plugin, func(menu: Control, box: MessageBox) -> void:
		for state: String in ["closed", "unavailable"]:
			menu._on_ad_offer_pressed()
			plugin.ad_status.emit(state, "")
			assert_eq(GameState.gold_dances(), 0, state)
			assert_true(box.visible and not box._cancel_button.visible, state + ": the player is told")
			box.close())


func test_leaving_or_cancelling_stops_a_loading_ad() -> void:
	var plugin := FakePlugin.new()
	_with_menu(plugin, func(menu: Control, box: MessageBox) -> void:
		menu._on_ad_offer_pressed()
		box._on_ok_pressed()  # "Cancel" while loading.
		assert_eq(plugin.calls, ["show", "cancel"] as Array[String])
		plugin.ad_status.emit("unavailable", "")
		assert_true(not box.visible, "a late answer doesn't open a message")
		menu._on_ad_offer_pressed())
	assert_eq(plugin.calls, ["show", "cancel", "show", "cancel"] as Array[String], "leaving the menu cancels")


func test_privacy_choices() -> void:
	var plugin := FakePlugin.new()
	_with_menu(plugin, func(menu: Control, box: MessageBox) -> void:
		menu._on_watch_ads_pressed()
		box._on_extra_pressed()
		assert_eq(plugin.calls, ["privacy"] as Array[String])
		plugin.ad_status.emit("privacy_done", "")
		assert_true(not box.visible, "back to the menu")
		assert_eq(GameState.gold_dances(), 0))


func test_computer_version_has_no_ads() -> void:
	_with_menu(null, func(menu: Control, box: MessageBox) -> void:
		menu._on_watch_ads_pressed()
		assert_true(box.visible and not box._extra_button.visible and not box._cancel_button.visible)
		menu._ads.show_ad()
		assert_true(not menu._ads.busy, "nothing to wait for"))


func test_gold_dances_run_out() -> void:
	var saved: int = GameState.settings["gold_dances"]
	GameState.settings["gold_dances"] = 1
	GameState.use_gold_dance()
	assert_eq(GameState.gold_dances(), 0)
	GameState.use_gold_dance()
	assert_eq(GameState.gold_dances(), 0, "never below zero")
	GameState.settings["gold_dances"] = saved
	GameState.save_settings()
