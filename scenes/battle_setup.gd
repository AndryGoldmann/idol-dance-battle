extends Control
## Local battle (2-4 players take turns on the same song) or accepting a challenge code.

const MIN_PLAYERS := 2
const MAX_PLAYERS := 4

@onready var header: Label = %Header
@onready var players_section: Control = %PlayersSection
@onready var player_names: VBoxContainer = %PlayerNames
@onready var count_label: Label = %CountLabel
@onready var challenge_section: Control = %ChallengeSection
@onready var code_edit: LineEdit = %CodeEdit
@onready var code_status: Label = %CodeStatus

var _count := 2
var _names: Array[String] = []


func _ready() -> void:
	var is_challenge := GameState.mode == GameState.Mode.CHALLENGE
	header.text = "Accept a challenge" if is_challenge else "Local battle"
	players_section.visible = not is_challenge
	challenge_section.visible = is_challenge
	code_status.text = "Paste the code your friend shared. You need the same song file."
	for i in MAX_PLAYERS:
		_names.append(tr("Player %d") % (i + 1))
	_names[0] = I18n.numbered(str(GameState.settings["player_name"]))
	_rebuild_names()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_on_back_pressed()


func _rebuild_names() -> void:
	for child in player_names.get_children():
		child.queue_free()
	for i in _count:
		var edit := LineEdit.new()
		edit.text = _names[i]
		edit.placeholder_text = tr("Player %d") % (i + 1)
		edit.max_length = 16
		edit.custom_minimum_size = Vector2(0, 72)
		edit.text_changed.connect(_on_name_changed.bind(i))
		player_names.add_child(edit)
	count_label.text = tr("%d players") % _count


func _on_name_changed(new_text: String, index: int) -> void:
	_names[index] = new_text


func _on_minus_pressed() -> void:
	_count = maxi(MIN_PLAYERS, _count - 1)
	_rebuild_names()


func _on_plus_pressed() -> void:
	_count = mini(MAX_PLAYERS, _count + 1)
	_rebuild_names()


func _on_continue_pressed() -> void:
	GameState.setup_players(_names.slice(0, _count))
	GameState.go(GameState.SCENE_SONG_SELECT)


func _on_paste_pressed() -> void:
	code_edit.text = DisplayServer.clipboard_get().strip_edges()


func _on_accept_pressed() -> void:
	var result := GameState.accept_challenge(code_edit.text)
	if not result["ok"]:
		code_status.text = str(result["error"])
		return
	code_status.text = tr("Challenge accepted: %s") % result["title"]
	GameState.go(GameState.SCENE_STAGE)


func _on_back_pressed() -> void:
	GameState.go(GameState.SCENE_MENU)
