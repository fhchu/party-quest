extends "res://tests/sim/world_fixture.gd"
## Slain units: immediate removal from combat, knockback with wall sliding,
## fade lifetime, frozen worlds, and room transitions.

const RoomPlan := preload("res://sim/room_plan.gd")
const Snapshot := preload("res://net/snapshot.gd")
const WorldSnapshot := preload("res://sim/world_snapshot.gd")

## Fade length pinned for these tests: longer than PINNED_DATA.knockback_ticks (6).
const FADE_TICKS := 10


func before_test() -> void:
	super.before_test()
	_pin({ "slain_fade_ticks": FADE_TICKS })


func test_a_slain_unit_leaves_combat_immediately_and_fades_with_knockback() -> void:
	var enemy := _add_unit_in_reach(Units.turret_type)
	enemy.health = 1
	var start := enemy.pos
	_press()
	WorldSimulator.step(world)
	assert_array(world.units).is_empty()
	assert_int(world.slain.size()).is_equal(1)
	assert_int(world.slain[0].fade_ticks_left).is_equal(10)
	var snap := WorldSnapshot.of(world)
	assert_int(snap.units.size()).is_equal(1)
	assert_int(snap.units[0].id).is_equal(enemy.id)
	assert_float(snap.units[0].fade_ticks_left).is_equal(10.0)
	assert_int(snap.units[0].ticks_since_struck).is_equal(Snapshot.STRUCK_LONG_AGO)
	# knockback_ticks 6 moves it east by knockback_px 24.
	_advance(6)
	assert_vector(world.slain[0].pos).is_equal_approx(
			start + Vector2(24, 0), Vector2.ONE * KNOCKBACK_TOLERANCE)
	# FADE_TICKS 10 less 6 ticks elapsed.
	assert_int(world.slain[0].fade_ticks_left).is_equal(4)
	# 3 more ticks leaves 1 tick before disappearance.
	_advance(3)
	assert_int(world.slain.size()).is_equal(1)
	assert_int(world.slain[0].fade_ticks_left).is_equal(1)
	WorldSimulator.step(world)
	assert_array(world.slain).is_empty()
	assert_array(WorldSnapshot.of(world).units).is_empty()


func test_a_slain_unit_never_deals_contact_damage_while_fading() -> void:
	var enemy := _add_unit(_player().pos + Vector2(UNIT_SIZE.x / 2, 0), Units.turret_type)
	enemy.health = 1
	enemy.pushed_by_swings = false
	_press()
	WorldSimulator.step(world)
	assert_array(world.units).is_empty()
	assert_int(world.slain.size()).is_equal(1)
	_advance(5)
	assert_int(_player().health).is_equal(MAX_HEALTH)


func test_a_slain_unpushable_unit_fades_in_place() -> void:
	var enemy := _add_unit_in_reach(Units.turret_type)
	enemy.health = 1
	enemy.pushed_by_swings = false
	var start := enemy.pos
	_press()
	WorldSimulator.step(world)
	_advance(6)
	assert_vector(world.slain[0].pos).is_equal(start)
	_advance(4)
	assert_array(world.slain).is_empty()


func test_a_slain_unit_knockback_stops_at_walls() -> void:
	var wall_x := WorldState.data.floor_area.end.x
	var near_wall := Vector2(wall_x - UNIT_SIZE.x / 2 - 4.0, _player().pos.y)
	_player().pos = near_wall - Vector2(SWING_RADIUS / 2, 0)
	var enemy := _add_unit(near_wall, Units.turret_type)
	enemy.health = 1
	_press()
	WorldSimulator.step(world)
	_advance(6)
	# Kept inside floor_area's east wall.
	assert_float(world.slain[0].pos.x).is_equal_approx(
			wall_x - UNIT_SIZE.x / 2, KNOCKBACK_TOLERANCE)


func test_a_charging_unit_slain_mid_charge_still_receives_knockback() -> void:
	var enemy := _add_unit_in_reach(Units.turret_type)
	enemy.health = 1
	enemy.charge = Charge.new()
	enemy.state = Unit.State.CHARGING
	var start := enemy.pos
	_press()
	WorldSimulator.step(world)
	assert_int(world.slain.size()).is_equal(1)
	_advance(6)
	# knockback_px 24 east over knockback_ticks 6.
	assert_vector(world.slain[0].pos).is_equal_approx(
			start + Vector2(24, 0), Vector2.ONE * KNOCKBACK_TOLERANCE)


func test_a_slain_unit_keeps_moving_and_fading_while_the_world_is_frozen() -> void:
	var enemy := _add_unit_in_reach(Units.turret_type)
	enemy.health = 1
	var start := enemy.pos
	_press()
	WorldSimulator.step(world)
	var player_pos := _player().pos
	WorldSimulator.show_result(world)
	_steer(Vector2.LEFT)
	_advance(6)
	# Frozen: player stays put while the slain unit finishes knockback.
	assert_vector(_player().pos).is_equal(player_pos)
	assert_vector(world.slain[0].pos).is_equal_approx(
			start + Vector2(24, 0), Vector2.ONE * KNOCKBACK_TOLERANCE)
	_advance(4)
	assert_array(world.slain).is_empty()


func test_entering_another_room_clears_slain_units() -> void:
	var enemy := _add_unit_in_reach(Units.turret_type)
	enemy.health = 1
	_press()
	WorldSimulator.step(world)
	assert_int(world.slain.size()).is_equal(1)
	WorldSimulator.enter_room(world, RoomPlan.new())
	assert_array(world.slain).is_empty()


func test_a_second_swing_on_the_same_tick_skips_an_already_slain_unit() -> void:
	var enemy := _add_unit_in_reach(Units.turret_type)
	enemy.health = 1
	_add_armed_player(world, 2)
	world.players[2].pos = _player().pos
	world.players[2].facing = _player().facing
	_press()
	WorldSimulator.set_input(world, 2, Vector2.ZERO, PackedByteArray([1]), 0)
	WorldSimulator.step(world)
	assert_int(world.swing_contacts.size()).is_equal(1)
	assert_int(world.slain.size()).is_equal(1)
