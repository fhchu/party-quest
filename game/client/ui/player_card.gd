extends MarginContainer
## One seat in the party bar: an icon in the seat's color, the name and a
## health bar with a status label on it, filled green while the seat is
## ready. The slot keeps its place when the
## seat is empty, so cards don't move as people come and go.

const Palette := preload("res://client/palette.gd")
const GameView := preload("res://client/game_view.gd")

const NAME_TEXT := "Player %d"
## The bar's look while the seat is ready (theme.tres).
const READY_BAR := &"ReadyBar"
## How faint a disconnected player's icon is, under its "d/c".
const DISCONNECTED_ALPHA := 0.3

@onready var _card: Control = %Card
@onready var _icon: ColorRect = %Icon
@onready var _disconnected: Label = %Disconnected
@onready var _name: Label = %Name
@onready var _bar: ProgressBar = %Bar
@onready var _status: Label = %Status


## Shows seat [param id]'s [param card], or an empty slot if it's null.
func show_card(id: int, card: GameView.Card) -> void:
	var shown := card != null
	if _card.visible != shown:
		_card.visible = shown
	if not shown:
		return
	var color := Palette.player_color(id)
	if _icon.color != color:
		_icon.color = color
	var alpha := DISCONNECTED_ALPHA if card.disconnected else 1.0
	if _icon.modulate.a != alpha:
		_icon.modulate.a = alpha
	if _disconnected.visible != card.disconnected:
		_disconnected.visible = card.disconnected
	var label := NAME_TEXT % id
	if _name.text != label:
		_name.text = label
	_show_bar(card)


func _show_bar(card: GameView.Card) -> void:
	if _bar.max_value != card.max_health:
		_bar.max_value = card.max_health
	if _bar.value != card.health:
		_bar.value = card.health
	var bar_variation := READY_BAR if card.ready else &""
	if _bar.theme_type_variation != bar_variation:
		_bar.theme_type_variation = bar_variation
	if _status.text != card.status_text:
		_status.text = card.status_text
