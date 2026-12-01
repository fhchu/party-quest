extends GdUnitTestSuite
## The shield toggle unit in town: hitting it gives or removes a shield.

const Lobby := preload("res://server/lobby.gd")
const PlayerData := preload("res://server/player_data.gd")
const Seat := preload("res://server/seat.gd")
const LobbyDriver := preload("res://tests/server/lobby_driver.gd")
const Item := preload("res://shared/data/item.gd")
const Items := preload("res://shared/data/items.gd")
const Player := preload("res://sim/player.gd")
const Action := preload("res://sim/action.gd")
const ActionGuard := preload("res://sim/action_guard.gd")

const SHIELD: Item = preload("res://shared/data/items/item_shield.tres")
const ITEMS: Items = preload("res://shared/data/items.tres")

var d: LobbyDriver


func before_test() -> void:
	d = LobbyDriver.new()


func test_hitting_it_toggles_the_hitters_shield_slot_and_client_state() -> void:
	var a := d.join("a")
	var b := d.join("b")
	assert_int(a.player_data.quantity_of(SHIELD.id)).is_equal(0)
	assert_bool(d.swing_at(a, Lobby.TOGGLE_SHIELD)).is_true()
	assert_int(a.player_data.quantity_of(SHIELD.id)).is_equal(1)
	assert_str(a.player_data.slot_items[Lobby.TOGGLED_SHIELD_SLOT]).is_equal(SHIELD.id)
	assert_object(_slot_action(a)).is_instanceof(ActionGuard)
	assert_int(b.player_data.quantity_of(SHIELD.id)).is_equal(0)
	var seen := d.lobby.state().find_seat(a.player_id)
	var shield := ITEMS.items.find(SHIELD)
	assert_int(seen.inventory.get(shield, 0)).is_equal(1)
	assert_int(seen.slot_items[Lobby.TOGGLED_SHIELD_SLOT]).is_equal(shield)
	d.swing_at(a, Lobby.TOGGLE_SHIELD)
	assert_int(a.player_data.quantity_of(SHIELD.id)).is_equal(0)
	assert_str(a.player_data.slot_items[Lobby.TOGGLED_SHIELD_SLOT]).is_equal(
			PlayerData.EMPTY_SLOT)
	assert_object(_slot_action(a)).is_null()


func test_toggling_keeps_swinging_and_carries_the_guard_into_the_run() -> void:
	var a := d.join("a")
	d.press_at(a, d.unit_on_hit(Lobby.TOGGLE_SHIELD))
	var p: Player = d.lobby.world.players[a.player_id]
	d.step_until(func() -> bool: return a.player_data.quantity_of(SHIELD.id) > 0,
			LobbyDriver.swing_ticks())
	assert_int(a.player_data.quantity_of(SHIELD.id)).is_equal(1)
	assert_bool(LobbyDriver.is_swinging(p)).is_true()
	d.lobby.set_ready(a, true)
	assert_bool(d.lobby.start_run(0)).is_true()
	assert_object(_slot_action(a)).is_instanceof(ActionGuard)


func _slot_action(seat: Seat) -> Action:
	var p: Player = d.lobby.world.players[seat.player_id]
	return p.slot_actions[Lobby.TOGGLED_SHIELD_SLOT]
