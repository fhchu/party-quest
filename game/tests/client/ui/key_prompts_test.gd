extends GdUnitTestSuite
## The key prompts caption each occupied slot's key with its item's name and
## hide empty slots and inactive prompt groups.

const GameView := preload("res://client/game_view.gd")
const KeyPrompts := preload("res://client/ui/key_prompts.gd")
const KeyPromptsScene := preload("res://client/ui/key_prompts.tscn")

var _prompts: KeyPrompts


func before_test() -> void:
	_prompts = auto_free(KeyPromptsScene.instantiate())
	add_child(_prompts)


## An item named [param display_name].
func _item(display_name: String) -> GameView.ItemSlot:
	var slot := GameView.ItemSlot.new()
	slot.display_name = display_name
	return slot


func _caption(slot: int) -> String:
	return (_prompts.get_node("%%Slot%dCaption" % slot) as Label).text


func _shown(path: NodePath) -> bool:
	return (_prompts.get_node(path) as Control).is_visible_in_tree()


func test_slot_captions_follow_items_and_hide_when_empty() -> void:
	_prompts.show_prompts(false, true, _item("Blade"), _item("Buckler"))
	assert_array([_caption(1), _caption(2)]).is_equal(["Blade", "Buckler"])
	assert_bool(_shown(^"%Slot1")).is_true()
	assert_bool(_shown(^"%Slot2")).is_true()
	_prompts.show_prompts(false, true, _item("Blade"), null)
	assert_bool(_shown(^"%Slot1")).is_true()
	assert_bool(_shown(^"%Slot2")).is_false()
	_prompts.show_prompts(false, true, null, null)
	assert_bool(_shown(^"%Slot1")).is_false()
	assert_bool(_shown(^"%Slot2")).is_false()
	assert_bool(_prompts.visible).is_false()


func test_move_and_action_groups_show_and_hide_independently() -> void:
	_prompts.show_prompts(true, false, _item("Blade"), null)
	assert_bool(_shown(^"%Move")).is_true()
	assert_bool(_shown(^"%Slot1")).is_false()
	_prompts.show_prompts(false, true, _item("Blade"), null)
	assert_bool(_shown(^"%Move")).is_false()
	assert_bool(_shown(^"%Slot1")).is_true()
