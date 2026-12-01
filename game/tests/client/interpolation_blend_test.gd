extends GdUnitTestSuite
## What interpolator.gd draws between two snapshots, and its jitter estimate.

const Interpolator := preload("res://client/interpolator.gd")
const WorldView := preload("res://client/world_view.gd")

## Any time after the clock started.
const NOW := 10.0


func test_a_new_worlds_first_snapshot_replaces_the_old_world() -> void:
	var fresh := Interpolator.new()
	var old := WorldView.new()
	old.tick = 100
	var swinging := WorldView.Player.new()
	swinging.slot_ticks = PackedByteArray([5])
	old.players.append(swinging)
	fresh.add(old, NOW)
	var next := WorldView.new()
	next.tick = old.tick + 1
	next.layout_number = old.layout_number + 1
	fresh.add(next, NOW + GameTime.TICK_SEC)
	# Long before the new snapshot's time: without the reset, the old world
	# (and its swing) would be drawn here.
	var drawn := fresh.view(NOW - 1.0)
	assert_int(drawn.layout_number).is_equal(next.layout_number)
	assert_array(drawn.players).is_empty()


func test_early_in_a_blend_everything_but_motion_comes_from_the_newer_snapshot() -> void:
	var fresh := Interpolator.new()
	var a := _with_a_player_and_a_unit(100)
	var b := _with_a_player_and_a_unit(101)
	b.players[0].health = a.players[0].health - 1
	b.players[0].slot_ticks = PackedByteArray([5, 7])
	b.units[0].ticks_since_struck = 0
	b.graphics_seed = a.graphics_seed + 1
	fresh.add(a, NOW)
	fresh.add(b, NOW + GameTime.TICK_SEC)
	# A quarter of the way from a to b.
	var drawn := fresh.view(NOW + fresh.delay_sec + GameTime.TICK_SEC / 4)
	assert_int(drawn.tick).is_equal(b.tick)
	assert_int(drawn.players[0].health).is_equal(b.players[0].health)
	assert_array(drawn.players[0].slot_ticks).is_equal(b.players[0].slot_ticks)
	assert_int(drawn.units[0].ticks_since_struck).is_equal(0)
	assert_int(drawn.graphics_seed).is_equal(b.graphics_seed)
	# A quarter of the way from (100, 0) to (101, 0).
	assert_vector(drawn.players[0].pos).is_equal_approx(Vector2(100.25, 0), Vector2.ONE * 0.001)


func test_units_blend_with_their_own_earlier_position() -> void:
	var fresh := Interpolator.new()
	var a := WorldView.new()
	a.tick = 100
	var b := WorldView.new()
	b.tick = a.tick + 1
	a.units.append(_unit(1, Vector2(100, 0)))
	a.units.append(_unit(2, Vector2(200, 0)))
	# Unit 1 is gone in b; unit 2 hasn't moved.
	b.units.append(a.units[1].copy())
	fresh.add(a, NOW)
	fresh.add(b, NOW + GameTime.TICK_SEC)
	var drawn := fresh.view(NOW + fresh.delay_sec + GameTime.TICK_SEC / 2)
	assert_int(drawn.units.size()).is_equal(1)
	assert_vector(drawn.units[0].pos).is_equal(a.units[1].pos)


## Feeds [param count] snapshots, each [param late] by the matching entry
## (cycling), and returns the measured jitter.
func _jitter_of(lates: Array[float], count: int) -> int:
	var fresh := Interpolator.new()
	var frame := 1.0 / 60
	var now := 0.0
	for i in count:
		var snap := WorldView.new()
		snap.tick = i + 1
		var arrived := Interpolator.time_of(snap) + lates[i % lates.size()]
		while now + frame < arrived:
			now += frame
			fresh.update(now, frame)
		fresh.add(snap, arrived)
		fresh.update(arrived, arrived - now)
		now = arrived
	return fresh.jitter_ms()


func test_a_steady_link_has_no_jitter() -> void:
	assert_int(_jitter_of([0.05], 200)).is_equal(0)


func test_uneven_arrivals_measure_their_spread() -> void:
	# Alternating 20 ms and 60 ms late: each snapshot's delay differs from
	# the last by 40 ms, which the estimate settles on.
	assert_int(_jitter_of([0.02, 0.06], 200)).is_equal(40)


func test_a_charge_windup_held_in_both_snapshots_blends() -> void:
	var fresh := Interpolator.new()
	var a := WorldView.new()
	a.tick = 100
	var b := WorldView.new()
	b.tick = a.tick + 1
	a.units.append(WorldView.Unit.new())
	b.units.append(WorldView.Unit.new())
	a.units[0].charge_windup_ticks_left = 4
	b.units[0].charge_windup_ticks_left = 3
	fresh.add(a, NOW)
	fresh.add(b, NOW + GameTime.TICK_SEC)
	var drawn := fresh.view(NOW + fresh.delay_sec + 0.5 / GameTime.TICK_RATE)
	assert_float(drawn.units[0].charge_windup_ticks_left).is_equal_approx(3.5, 0.001)


func test_a_slain_units_fade_ticks_blend_between_snapshots() -> void:
	var fresh := Interpolator.new()
	var a := WorldView.new()
	a.tick = 100
	var b := WorldView.new()
	b.tick = a.tick + 1
	a.units.append(_unit(1, Vector2(100, 0)))
	b.units.append(_unit(1, Vector2(104, 0)))
	a.units[0].fade_ticks_left = 10
	b.units[0].fade_ticks_left = 9
	fresh.add(a, NOW)
	fresh.add(b, NOW + GameTime.TICK_SEC)
	var drawn := fresh.view(NOW + fresh.delay_sec + 0.5 / GameTime.TICK_RATE)
	assert_float(drawn.units[0].fade_ticks_left).is_equal_approx(9.5, 0.001)
	assert_vector(drawn.units[0].pos).is_equal_approx(Vector2(102, 0), Vector2.ONE * 0.001)


func test_repeated_blends_and_reset_keep_frozen_view_intact() -> void:
	var fresh := Interpolator.new()
	var a := WorldView.new()
	a.tick = 100
	a.units.append(_unit(1, Vector2(10, 0)))
	a.units.append(_unit(2, Vector2(20, 0)))
	var b := WorldView.new()
	b.tick = 101
	b.units.append(_unit(2, Vector2(30, 0)))
	fresh.add(a, NOW)
	fresh.add(b, NOW + GameTime.TICK_SEC)
	var first := fresh.view(NOW + fresh.delay_sec + GameTime.TICK_SEC / 4)
	assert_vector(first.units[0].pos).is_equal_approx(Vector2(22.5, 0), Vector2.ONE * 0.001)
	var second := fresh.view(NOW + fresh.delay_sec + GameTime.TICK_SEC * 0.75)
	assert_vector(second.units[0].pos).is_equal_approx(Vector2(27.5, 0), Vector2.ONE * 0.001)
	fresh.reset()
	assert_object(fresh.view(NOW + 1.0)).is_null()
	assert_int(second.units.size()).is_equal(1)
	assert_vector(second.units[0].pos).is_equal_approx(Vector2(27.5, 0), Vector2.ONE * 0.001)


## A view at [param tick] holding a player at (tick, 0) and a unit.
func _with_a_player_and_a_unit(tick: int) -> WorldView:
	var view := WorldView.new()
	view.tick = tick
	var p := WorldView.Player.new()
	p.pos = Vector2(tick, 0)
	view.players.append(p)
	view.units.append(WorldView.Unit.new())
	return view


func _unit(id: int, pos: Vector2) -> WorldView.Unit:
	var d := WorldView.Unit.new()
	d.id = id
	d.pos = pos
	return d
