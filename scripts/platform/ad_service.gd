class_name AdService
extends Node
## Ads the player chooses to watch with the "Watch Ads" button in the main menu, for gold pose cards.
##
## Android only: the ad comes from Google AdMob through the IdolPose plugin (AdPlayer.kt), which
## first asks for consent where the law requires it. Nothing is loaded or sent before the player
## agrees to watch an ad. The plugin has Google's TEST IDs for now: test ads only, no income (see
## docs/WHAT_YOU_NEED.md). Only scenes/main_menu.gd may use this class, and only from a button:
## tools/validate_scripts.py (A011) fails otherwise.

## "rewarded": the reward was added. "closed": closed early, no reward. "unavailable": no ad.
## "privacy_done", "privacy_not_needed", "privacy_unavailable": answers to show_privacy_choices().
signal finished(result: String)

const SINGLETON := "IdolPose"
const REWARD_DANCES := 3  ## Dances with gold pose cards for one ad. The offer must say this number.

var busy := false  ## Waiting for an ad or a privacy form.
var _rewarded := false
var _plugin: Object


func _ready() -> void:
	if _plugin == null and OS.get_name() == "Android" and Engine.has_singleton(SINGLETON):
		_plugin = Engine.get_singleton(SINGLETON)
	if _plugin != null:
		_plugin.connect("ad_status", _on_status)


## The player left the menu: an ad that is still loading must not appear later.
func _exit_tree() -> void:
	cancel()
	if _plugin != null:
		_plugin.disconnect("ad_status", _on_status)


func is_supported() -> bool:
	return _plugin != null


## Loads one ad and shows it. Only call this once the player has agreed to the offer.
func show_ad() -> void:
	if _begin():
		_plugin.call("showRewardedAd")


## Lets the player see or change their consent for ads.
func show_privacy_choices() -> void:
	if _begin():
		_plugin.call("showAdPrivacyChoices")


func cancel() -> void:
	if busy:
		busy = false
		_plugin.call("cancelAd")


func _begin() -> bool:
	if _plugin == null or busy:
		return false
	busy = true
	_rewarded = false
	return true


func _on_status(state: String, _detail: String) -> void:
	match state:
		"rewarded":
			# Saved right away, before the ad is closed. Only one reward per ad.
			if not _rewarded:
				_rewarded = true
				GameState.add_gold_dances(REWARD_DANCES)
				finished.emit("rewarded")
		"closed":
			busy = false
			if not _rewarded:
				finished.emit("closed")
		_:
			if busy:  # Not after the player stopped waiting.
				busy = false
				finished.emit(state)
