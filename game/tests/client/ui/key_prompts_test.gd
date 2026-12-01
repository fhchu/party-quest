extends GdUnitTestSuite
## The key prompts caption each slot's key with its item's name, and keep
## every key in its place whatever the slots hold and whether they show.

const GameView := preload("res://client/game_view.gd")
const ClientLoader := preload("res://client/client_loader.gd")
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


## Where the move keys and each slot's keys are, once laid out.
func _key_places() -> Array:
	await await_idle_frame()
	var places := []
	for path: String in ["%Move", "%Slot1", "%Slot2"]:
		places.append((_prompts.get_node(path) as Control).global_position)
	return places


## Whether the keys at [param path] show: they turn transparent rather than
## hide, so they keep their places.
func _keys_shown(path: NodePath) -> bool:
	var keys: Control = _prompts.get_node(path)
	return keys.is_visible_in_tree() and not is_zero_approx(keys.modulate.a)


func test_slot_captions_follow_items_and_clear_when_empty() -> void:
	_prompts.show_prompts(false, true, _item("Blade"), _item("Buckler"))
	assert_array([_caption(1), _caption(2)]).is_equal(["Blade", "Buckler"])
	_prompts.show_prompts(false, true, _item("Buckler"), _item("Blade"))
	assert_array([_caption(1), _caption(2)]).is_equal(["Buckler", "Blade"])
	_prompts.show_prompts(false, true, null, null)
	assert_array([_caption(1), _caption(2)]).is_equal(["", ""])
	assert_bool(_keys_shown(^"%Slot1")).is_true()
	assert_bool(_keys_shown(^"%Slot2")).is_true()


func test_keys_keep_their_places_as_captions_and_visibility_change() -> void:
	# Names of one width would leave nothing that could move the keys.
	assert_int(_caption_widths().size()).is_greater(1)
	_prompts.show_prompts(true, true, null, null)
	var base := await _key_places()
	for look in ClientLoader.item_looks:
		var held := _item(look.display_name)
		_prompts.show_prompts(true, true, held, held)
		assert_array(await _key_places()) \
				.override_failure_message("moved for " + look.display_name).is_equal(base)
	_prompts.show_prompts(true, false, null, null)
	assert_bool(_keys_shown(^"%Slot1")).is_false()
	assert_array(await _key_places()).is_equal(base)
	_prompts.show_prompts(false, true, null, null)
	assert_bool(_keys_shown(^"%Move")).is_false()
	assert_array(await _key_places()).is_equal(base)


## Each width the data's item names have in a caption.
func _caption_widths() -> Dictionary:
	var caption := _prompts.get_node("%Slot1Caption") as Label
	var font := caption.get_theme_font(&"font")
	var out := {}
	for look in ClientLoader.item_looks:
		out[font.get_string_size(look.display_name, HORIZONTAL_ALIGNMENT_LEFT, -1,
				caption.get_theme_font_size(&"font_size")).x] = true
	return out
