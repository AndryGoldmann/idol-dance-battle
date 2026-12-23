class_name I18n
extends RefCounted
## The game's languages. Every text is written in English in the scenes and scripts; Godot looks
## up the translation (data/translations.json) when it shows a Label or Button. Texts put together
## in code go through tr() or I18n.t().

const PATH := "res://data/translations.json"
## Default names that end in a number, e.g. "Player 2". They're stored in English.
const NUMBERED: Array[String] = ["Player %d", "My move %d", "Move %d"]

static var _languages: Array[Dictionary] = []


## [{"code", "name", "font"}], English first.
static func languages() -> Array[Dictionary]:
	if _languages.is_empty():
		_load()
	return _languages


## Switches the language. "" = the phone's own language, or English if the game doesn't have it.
static func apply(code: String) -> void:
	languages()
	var known := _languages.any(func(l: Dictionary) -> bool: return l["code"] == code)
	var chosen := code if known else match_locale(OS.get_locale())
	TranslationServer.set_locale(chosen)
	_use_fonts(chosen)


## Game language for a system locale such as "es_MX", "pt_BR" or "zh_Hant_TW".
static func match_locale(locale: String) -> String:
	var parts := locale.replace("-", "_").split("_")
	if parts[0] == "zh":
		# Only Traditional Chinese is available; Simplified Chinese readers get English.
		for p in ["TW", "HK", "MO", "Hant"]:
			if parts.has(p):
				return "zh_TW"
		return "en"
	for l in languages():
		if l["code"] == parts[0]:
			return parts[0]
	return "en"


static func t(text: String) -> String:
	return str(TranslationServer.translate(text))


## Translates default names such as "Player 2"; any other name is returned as it is.
static func numbered(text: String) -> String:
	for pattern in NUMBERED:
		var prefix := pattern.trim_suffix("%d")
		var number := text.trim_prefix(prefix)
		if text.begins_with(prefix) and number.is_valid_int():
			return t(pattern) % number.to_int()
	return t(text)


static func _load() -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if typeof(data) != TYPE_DICTIONARY:
		_languages.append({"code": "en", "name": "English"})
		return
	for l: Dictionary in data["languages"]:
		_languages.append(l)
		if l["code"] == "en":
			continue
		var translation := Translation.new()
		translation.locale = l["code"]
		for key: String in data["strings"]:
			var text := str(data["strings"][key].get(l["code"], ""))
			if not text.is_empty():
				translation.add_message(key, text)
		TranslationServer.add_translation(translation)


## Adds the fonts for Chinese, Japanese and Korean behind the normal one. The current language
## goes first: the same character is drawn differently in Taiwan and Japan. Characters that aren't
## in these small fonts (song titles) come from the phone's own fonts.
static func _use_fonts(code: String) -> void:
	var base := ThemeDB.get_default_theme().default_font
	if base == null:
		return
	var fonts: Array[Font] = []
	for l in _languages:
		var path := str(l.get("font", ""))
		if path.is_empty() or not ResourceLoader.exists(path):
			continue
		var font := load(path) as Font
		if l["code"] == code:
			fonts.push_front(font)
		else:
			fonts.append(font)
	base.fallbacks = fonts
