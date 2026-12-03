extends "res://client/ui/round_button.gd"
## A touch button for one item slot: it presses the slot's action as its key
## does, and draws the slot's item's icon, lit while the action is held, by
## this button or by its key. Sized to the circle that holds an
## icon of [constant ICON_SIZE], whether or not one shows.

## How big an icon draws, in px along its longer side, whatever its image's
## size.
## PLACEHOLDER (design): untuned.
const ICON_SIZE := 32.0

## The input action it presses.
@export var action: StringName

@onready var _circle: Panel = %Circle
@onready var _icon: Sprite2D = %Icon


## How much to scale an icon image of [param image_size] so its longer side
## is [constant ICON_SIZE].
static func icon_scale(image_size: Vector2) -> float:
	return ICON_SIZE / maxf(image_size.x, image_size.y)


## Presses or releases [param input_action] on [param viewport] as its key
## does: its state, and an event for the readers of _unhandled_input.
static func press_action(viewport: Viewport, input_action: StringName, down: bool) -> void:
	if down:
		Input.action_press(input_action)
	else:
		Input.action_release(input_action)
	var event := InputEventAction.new()
	event.action = input_action
	event.pressed = down
	# Walk out of any SubViewportContainer so the action reaches InputReader on
	# the outer viewport.
	var target := viewport
	while target is SubViewport and target.get_parent() is SubViewportContainer:
		target = target.get_parent().get_viewport()
	target.push_input(event, true)


func _ready() -> void:
	_fit_circle()
	button_down.connect(_press.bind(true))
	button_up.connect(_press.bind(false))


func _process(_delta: float) -> void:
	(_circle.material as ShaderMaterial).set_shader_parameter(
			&"pressed", Input.is_action_pressed(action))


## Draws [param icon]; null for none.
func show_icon(icon: Texture2D) -> void:
	_icon.texture = icon
	if icon:
		_icon.scale = Vector2.ONE * icon_scale(icon.get_size())


## The circle holds the whole icon, corners included, and is what you press.
func _fit_circle() -> void:
	var circle_radius := ICON_SIZE * sqrt(2.0) / 2.0
	size = Vector2.ONE * circle_radius * 2.0
	_circle.size = size
	_icon.position = size / 2.0
	(_circle.get_theme_stylebox(&"panel") as StyleBoxFlat).set_corner_radius_all(
			ceili(circle_radius))


func _press(down: bool) -> void:
	press_action(get_viewport(), action, down)
