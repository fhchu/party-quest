extends Node
## Draws the whole screen from a GameView: the world, and over it on a fixed
## low-res UI buffer the level select (when open), lobby UI, center notice,
## and debug overlay. The client and the UI gallery both draw through it, so
## they show the same screen.

## A square of the level select was tapped; [param level] is its, from 0.
signal level_tapped(level: int)

const GameView := preload("res://client/game_view.gd")
const WorldRenderer := preload("res://client/world_renderer.gd")
const LobbyUI := preload("res://client/ui/lobby_ui.gd")
const CenterNotice := preload("res://client/ui/center_notice.gd")
const LevelSelect := preload("res://client/ui/level_select.gd")

## Smallest upscale factor at which the LCD pixel-grid filter appears.
const MIN_LCD_SCALE := 3.0

## Whether the LCD pixel-grid filter is enabled; still inactive below
## [constant MIN_LCD_SCALE].
var lcd_filter_enabled := true:
	set(value):
		lcd_filter_enabled = value
		if is_node_ready():
			_update_lcd_filter()

@onready var _world: WorldRenderer = %World
@onready var _ui_viewport: SubViewport = %UIViewport
@onready var _level_select: LevelSelect = %LevelSelect
@onready var _lobby_ui: LobbyUI = %LobbyUI
@onready var _notice: CenterNotice = %Notice
## Top left, over the rest; see debug_stats.gd for what it shows.
@onready var _debug_overlay: Label = %DebugOverlay
@onready var _lcd_filter: ColorRect = %LCDFilter


func _ready() -> void:
	var base_size := Vector2i(
			ProjectSettings.get_setting("display/window/size/viewport_width"),
			ProjectSettings.get_setting("display/window/size/viewport_height"))
	_ui_viewport.size = base_size
	(_lcd_filter.material as ShaderMaterial).set_shader_parameter(&"base_size", Vector2(base_size))
	_level_select.level_tapped.connect(level_tapped.emit)
	get_viewport().size_changed.connect(_update_lcd_filter)
	_update_lcd_filter()


## Whether the LCD pixel-grid filter is currently drawing over the screen.
func is_lcd_filter_active() -> bool:
	return _lcd_filter.visible


## Draws the world, the level select, the lobby UI, the notice and the debug
## overlay from [param state].
func render(state: GameView) -> void:
	_world.show_view(state.world, state.my_id, state.waiting_for_ready, state.is_ready,
			state.slot_looks)
	_level_select.show_level_select(state.level_select_open, state.level_cursor)
	_lobby_ui.show_state(state)
	_notice.show_text(state.notice)
	_debug_overlay.visible = not state.debug_text.is_empty()
	_debug_overlay.text = state.debug_text


func _update_lcd_filter() -> void:
	var scale := get_viewport().get_final_transform().get_scale()
	_lcd_filter.visible = lcd_filter_enabled and minf(scale.x, scale.y) >= MIN_LCD_SCALE
