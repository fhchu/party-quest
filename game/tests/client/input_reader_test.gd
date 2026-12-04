extends GdUnitTestSuite
## Presses sort into keys, touches and input actions for the client.

const InputReader := preload("res://client/input_reader.gd")
const Client := preload("res://client/client.gd")
const GameRenderer := preload("res://client/game_renderer.gd")
const GameRendererScene := preload("res://client/game_renderer.tscn")
const GameView := preload("res://client/game_view.gd")
const TouchControlsScene := preload("res://client/ui/touch_controls.tscn")
const Protocol := preload("res://net/protocol.gd")


## Presses go to a viewport of the game's size, since the headless window
## isn't and would scale every touch.
var _screen: SubViewport


func before_test() -> void:
	_screen = auto_free(SubViewport.new())
	_screen.size = Vector2i(
			ProjectSettings.get_setting("display/window/size/viewport_width"),
			ProjectSettings.get_setting("display/window/size/viewport_height"))
	add_child(_screen)


func _reader() -> InputReader:
	var reader := InputReader.new(Client.INPUT_ACTIONS)
	_screen.add_child(reader)
	return reader


func _key_for(action: StringName) -> InputEventKey:
	var event := InputEventKey.new()
	var bound := InputMap.action_get_events(action)[0] as InputEventKey
	event.physical_keycode = bound.physical_keycode
	event.pressed = true
	return event


## Sends [param event] through the screen, as a real press would arrive.
func _press(event: InputEvent) -> void:
	_screen.push_input(event)
	await await_idle_frame()


func _touch(pos: Vector2, pressed := true) -> InputEventScreenTouch:
	var event := InputEventScreenTouch.new()
	event.position = pos
	event.pressed = pressed
	return event


func test_a_move_key_is_told_apart_from_other_keys() -> void:
	var reader := _reader()
	var seen: Array[bool] = []
	reader.key_pressed.connect(func(is_move_key: bool) -> void: seen.append(is_move_key))
	await _press(_key_for(&"move_up"))
	await _press(_key_for(&"use_item_1"))
	assert_array(seen).is_equal([true, false])


func test_a_touch_on_the_left_is_in_the_move_area_and_on_the_right_is_not() -> void:
	var reader := _reader()
	var width := float(_screen.size.x)
	var seen: Array[bool] = []
	reader.screen_touched.connect(func(in_move_area: bool) -> void: seen.append(in_move_area))
	await _press(_touch(Vector2(width * 0.1, 100)))
	await _press(_touch(Vector2(width * 0.9, 100)))
	await _press(_touch(Vector2(width * 0.1, 100), false))
	assert_array(seen).is_equal([true, false])


func test_the_touch_slot_1_button_presses_the_first_input_action() -> void:
	var reader := _reader()
	var controls: Control = TouchControlsScene.instantiate()
	_screen.add_child(controls)
	controls.show_buttons(true, GameView.ItemSlot.new(), null, false)
	var button_center: Vector2 = (controls.get_node("%Slot1Button") as Control) \
			.get_global_rect().get_center()
	var pressed: Array[int] = []
	reader.input_action_pressed.connect(func(index: int) -> void: pressed.append(index))
	await _press(_touch(button_center))
	await _press(_touch(button_center, false))
	assert_array(pressed).is_equal([0])


func test_the_touch_back_button_presses_the_second_input_action() -> void:
	var reader := _reader()
	var controls: Control = TouchControlsScene.instantiate()
	_screen.add_child(controls)
	controls.show_buttons(true, null, null, true)
	var back_center := (controls.get_node("%BackButton") as Control).get_global_rect().get_center()
	var pressed: Array[int] = []
	reader.input_action_pressed.connect(func(index: int) -> void: pressed.append(index))
	await _press(_touch(back_center))
	await _press(_touch(back_center, false))
	assert_array(pressed).is_equal([Protocol.InputAction.USE_ITEM_2])


func test_touch_slot_button_inside_game_renderer_reaches_input_reader() -> void:
	var reader := _reader()
	var renderer: GameRenderer = GameRendererScene.instantiate()
	_screen.add_child(renderer)
	var view := GameView.new()
	view.in_lobby = true
	view.prompts.action_prompt = GameView.ActionPrompt.BUTTONS
	view.item_slots = [GameView.ItemSlot.new()]
	renderer.render(view)
	await await_idle_frame()
	var button_center := (renderer.get_node("%LobbyUI/%TouchControls/%Slot1Button") as Control) \
			.get_global_rect().get_center()
	var pressed: Array[int] = []
	reader.input_action_pressed.connect(func(index: int) -> void: pressed.append(index))
	await _press(_touch(button_center))
	await _press(_touch(button_center, false))
	assert_array(pressed).is_equal([Protocol.InputAction.USE_ITEM_1])


func test_every_input_action_has_a_held_bit_and_a_counter_on_the_wire() -> void:
	assert_int(Client.INPUT_ACTIONS.size()).is_less_equal(Protocol.INPUT_ACTION_COUNT)


func test_each_input_actions_key_reports_its_index() -> void:
	var reader := _reader()
	var pressed: Array[int] = []
	reader.input_action_pressed.connect(func(index: int) -> void: pressed.append(index))
	await _press(_key_for(Client.INPUT_ACTIONS[1]))
	await _press(_key_for(Client.INPUT_ACTIONS[0]))
	await _press(_key_for(&"move_up"))
	assert_array(pressed).is_equal([1, 0, Protocol.InputAction.MOVE_UP])


func test_a_held_move_keys_repeats_count_as_presses() -> void:
	var reader := _reader()
	var pressed: Array[int] = []
	reader.input_action_pressed.connect(func(index: int) -> void: pressed.append(index))
	await _press(_echo_of(_key_for(&"move_right")))
	assert_array(pressed).is_equal([Protocol.InputAction.MOVE_RIGHT])


func test_a_held_item_keys_repeats_dont_count_as_presses() -> void:
	var reader := _reader()
	var pressed: Array[int] = []
	reader.input_action_pressed.connect(func(index: int) -> void: pressed.append(index))
	await _press(_echo_of(_key_for(&"use_item_1")))
	assert_array(pressed).is_empty()


func _echo_of(event: InputEventKey) -> InputEventKey:
	event.echo = true
	return event
