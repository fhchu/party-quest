extends MarginContainer
## One seat in the party bar: an icon in the seat's color, the name and a
## health bar framed in the seat's color with a status label on it. The slot
## keeps its place when the seat is empty, so cards don't move as people come
## and go.

const Palette := preload("res://client/palette.gd")
const GameView := preload("res://client/game_view.gd")

const NAME_TEXT := "Player %d"
## How faint a disconnected player's icon is, under its "D/C".
const DISCONNECTED_ALPHA := 0.3

static var _green_fill: StyleBoxTexture = _two_tone_fill(
		Palette.hp_bar_green_top, Palette.hp_bar_green_bottom)
static var _grey_fill: StyleBoxTexture = _two_tone_fill(
		Palette.hp_bar_grey_top, Palette.hp_bar_grey_bottom)

@onready var _card: Control = %Card
@onready var _icon: ColorRect = %Icon
@onready var _disconnected: Label = %Disconnected
@onready var _name: Label = %Name
@onready var _bar_frame: PanelContainer = %BarFrame
@onready var _bar: ProgressBar = %Bar
@onready var _status: Label = %Status
var _bar_frame_style: StyleBoxFlat
var _bar_green := false


static func _two_tone_fill(top: Color, bottom: Color) -> StyleBoxTexture:
	var image := Image.create_empty(1, 2, false, Image.FORMAT_RGBA8)
	image.set_pixel(0, 0, top)
	image.set_pixel(0, 1, bottom)
	var style := StyleBoxTexture.new()
	style.texture = ImageTexture.create_from_image(image)
	return style


func _ready() -> void:
	_bar_frame_style = StyleBoxFlat.new()
	_bar_frame_style.bg_color = Palette.hp_bar_bg
	_bar_frame_style.set_border_width_all(1)
	_bar_frame_style.set_content_margin_all(1)
	_bar_frame.add_theme_stylebox_override(&"panel", _bar_frame_style)
	_bar.add_theme_stylebox_override(&"fill", _grey_fill)


## Whether the health bar is currently filled green.
func is_bar_green() -> bool:
	return _bar_green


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
	if _bar_frame_style.border_color != color:
		_bar_frame_style.border_color = color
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
	if _bar_green != card.bar_green:
		_bar_green = card.bar_green
		_bar.add_theme_stylebox_override(&"fill", _green_fill if _bar_green else _grey_fill)
	if _status.text != card.status_text:
		_status.text = card.status_text
