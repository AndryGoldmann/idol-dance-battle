class_name AdService
extends RefCounted
## Ads the player chooses to watch with the "Watch Ads" button in the main menu.
##
## Switched off: no ad library is in the game, nothing is loaded and nothing is sent. When the game
## is approved, connect the ad network in show_ad() and set ENABLED to true. Only
## scenes/main_menu.gd may use this class: tools/validate_scripts.py (A011) fails otherwise.

const ENABLED := false


## Shows one ad. False when no ad can be shown.
static func show_ad() -> bool:
	if not ENABLED:
		return false
	push_warning("AdService is enabled, but no ad network is connected yet.")
	return false
