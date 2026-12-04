extends HBoxContainer
## The movement keys, shaped as on a keyboard, and each occupied item slot's
## key beside its caption. Keys are read from the input map so rebinding a key
## changes them too. Each group shows only when active (see GameView), and
## empty slots are hidden.

const GameView := preload("res://client/game_view.gd")

## In the order of the key caps: up on top; left, down, right below.
const MOVE_ACTIONS: Array[StringName] = [&"move_up", &"move_left", &"move_down", &"move_right"]
## For an action with no key bound.
const UNBOUND := "?"

@onready var _move_keys: Array[Label] = [%UpLabel, %LeftLabel, %DownLabel, %RightLabel]
@onready var _move: Control = %Move
@onready var _slot_1: Control = %Slot1
@onready var _slot_2: Control = %Slot2
@onready var _slot_1_caption: Label = %Slot1Caption
@onready var _slot_2_caption: Label = %Slot2Caption


## The first key bound to [param action], as printed on a US keyboard.
static func key_name(action: StringName) -> String:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			return (event as InputEventKey).as_text_physical_keycode()
	return UNBOUND


func _ready() -> void:
	for i in MOVE_ACTIONS.size():
		_move_keys[i].text = key_name(MOVE_ACTIONS[i])
	(%UseItem1KeyLabel as Label).text = key_name(&"use_item_1")
	(%UseItem2KeyLabel as Label).text = key_name(&"use_item_2")


## [param slot_1] and [param slot_2] are what the slots hold, null for
## nothing; an empty slot is hidden.
func show_prompts(show_move_keys: bool, show_action_keys: bool,
		slot_1: GameView.ItemSlot, slot_2: GameView.ItemSlot) -> void:
	_move.visible = show_move_keys
	_slot_1.visible = show_action_keys and slot_1 != null
	_slot_2.visible = show_action_keys and slot_2 != null
	_slot_1_caption.text = slot_1.display_name if slot_1 else ""
	_slot_2_caption.text = slot_2.display_name if slot_2 else ""
	visible = _move.visible or _slot_1.visible or _slot_2.visible
