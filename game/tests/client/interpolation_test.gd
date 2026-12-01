extends GdUnitTestSuite
## The adaptive drawing delay in interpolator.gd, tested through its public API.

const Interpolator := preload("res://client/interpolator.gd")
const WorldView := preload("res://client/world_view.gd")

## A 60 Hz display.
const FRAME_SEC := 1.0 / 60
## Any time after the clock started; the delay only looks back from it.
const NOW := 10.0
## Smoothing of _clock_offset after a single late snapshot shifts delay_ms()
## slightly around the nominal rise and fall rates.
const RATE_TOLERANCE_MS := 5

var interp: Interpolator


func before_test() -> void:
	interp = Interpolator.new()


func _snap_at(tick: int) -> WorldView:
	var snap := WorldView.new()
	snap.tick = tick
	return snap


## Steps [param target] at 60 Hz from [param start] up to [param until].
func _step_to(target: Interpolator, start: float, until: float) -> void:
	var at := start + FRAME_SEC
	while at < until:
		target.update(at, FRAME_SEC)
		at += FRAME_SEC


## Feeds [param count] on-time snapshots starting at [param first_tick] from
## [param start], stepping at 60 Hz between them. Returns the final time.
func _feed_steady(target: Interpolator, first_tick: int, count: int, start: float) -> float:
	var at := start
	for i in count:
		target.add(_snap_at(first_tick + i), at)
		target.update(at, FRAME_SEC)
		var next_at := at + GameTime.TICK_SEC
		_step_to(target, at, next_at)
		at = next_at
	return at


## Adds [param count] consecutive snapshots starting at [param first_tick], all
## arriving at [param arrived_at].
func _add_burst(target: Interpolator, first_tick: int, count: int, arrived_at: float) -> void:
	for i in count:
		target.add(_snap_at(first_tick + i), arrived_at)


func test_a_steady_link_stays_at_the_minimum_delay() -> void:
	_feed_steady(interp, 100, 30, NOW)
	assert_int(interp.delay_ms()).is_equal(roundi(Interpolator.MIN_DELAY_SEC * 1000))


func test_delay_grows_at_rise_rate_and_shrinks_at_fall_rate() -> void:
	var at := _feed_steady(interp, 100, 10, NOW)
	var min_ms := roundi(Interpolator.MIN_DELAY_SEC * 1000)
	assert_int(interp.delay_ms()).is_equal(min_ms)
	# Skip tick 110 while 111..115 arrive on time, then deliver 110 late by
	# 5 ticks (~167 ms) so the target jumps without pausing at the newest snap.
	at = _feed_steady(interp, 111, 5, at + GameTime.TICK_SEC)
	interp.add(_snap_at(110), at - GameTime.TICK_SEC)
	# Let _clock_offset smooth past the single late packet, then check 0.5 s of rise.
	var tick := 116
	var half_sec := roundi(0.5 * GameTime.TICK_RATE)
	at = _feed_steady(interp, tick, half_sec, at)
	tick += half_sec
	var earlier := interp.delay_ms()
	at = _feed_steady(interp, tick, half_sec, at)
	tick += half_sec
	var expected := roundi(Interpolator.RISE * 0.5 * 1000)
	assert_int(interp.delay_ms() - earlier).is_between(
			expected - RATE_TOLERANCE_MS, expected + RATE_TOLERANCE_MS)
	# Advance past TRANSIT_WINDOW_SEC so the late transit expires and target drops.
	var window := ceili((Interpolator.TRANSIT_WINDOW_SEC + 0.5) * GameTime.TICK_RATE)
	at = _feed_steady(interp, tick, window, at)
	tick += window
	earlier = interp.delay_ms()
	var one_sec := roundi(1.0 * GameTime.TICK_RATE)
	at = _feed_steady(interp, tick, one_sec, at)
	tick += one_sec
	expected = roundi(Interpolator.FALL * 1.0 * 1000)
	assert_int(earlier - interp.delay_ms()).is_between(
			expected - RATE_TOLERANCE_MS, expected + RATE_TOLERANCE_MS)
	# Continuing steady settles back to MIN_DELAY_SEC.
	_feed_steady(interp, tick, ceili(10.0 * GameTime.TICK_RATE), at)
	assert_int(interp.delay_ms()).is_equal(min_ms)


func test_long_frames_cap_how_much_the_delay_moves_at_once() -> void:
	var at := _feed_steady(interp, 100, 5, NOW)
	# Skip tick 105 while 106..111 arrive on time, then deliver 105 late by
	# 6 ticks (~200 ms) so target is far above MIN_DELAY_SEC without stalling.
	var after_skip := _feed_steady(interp, 106, 6, at + GameTime.TICK_SEC)
	var last_at := after_skip - GameTime.TICK_SEC
	interp.add(_snap_at(105), last_at)
	var earlier := interp.delay_ms()
	interp.update(last_at + FRAME_SEC, Interpolator.MAX_STEP_SEC * 50)
	var max_step_ms := roundi(Interpolator.RISE * Interpolator.MAX_STEP_SEC * 1000) + 1
	assert_int(interp.delay_ms() - earlier).is_greater(0)
	assert_int(interp.delay_ms() - earlier).is_less_equal(max_step_ms)


func test_drawing_pauses_at_the_newest_snapshot_up_to_the_max_delay() -> void:
	var at := _feed_steady(interp, 100, 5, NOW)
	var earlier := interp.delay_ms()
	_step_to(interp, at, at + Interpolator.MIN_DELAY_SEC + 0.08)
	assert_int(interp.delay_ms()).is_greater(earlier)
	_step_to(interp, at + Interpolator.MIN_DELAY_SEC + 0.08, at + Interpolator.MAX_DELAY_SEC * 2)
	assert_int(interp.delay_ms()).is_equal(roundi(Interpolator.MAX_DELAY_SEC * 1000))


func test_stalled_frames_and_queued_snapshots_leave_the_delay_alone() -> void:
	var at := _feed_steady(interp, 100, 5, NOW)
	var earlier := interp.delay_ms()
	# A frame longer than STALL_SEC doesn't pause drawing.
	var after_stall := at + Interpolator.STALL_SEC * 2
	interp.update(after_stall, FRAME_SEC)
	assert_int(interp.delay_ms()).is_equal(earlier)
	# A tab hidden for a minute hands over an old snapshot without growing the delay.
	var back := after_stall + 60.0
	interp.add(_snap_at(105), back)
	_step_to(interp, back, back + Interpolator.TRANSIT_WINDOW_SEC)
	assert_int(interp.delay_ms()).is_equal(earlier)


func test_a_snapshot_arriving_after_a_newer_one_still_sizes_the_delay() -> void:
	var newer := _snap_at(101)
	interp.add(newer, Interpolator.time_of(newer))
	var late := _snap_at(100)
	var arrived := Interpolator.time_of(newer) + Interpolator.DEAD_ZONE_SEC * 3
	interp.update(arrived, FRAME_SEC)
	assert_bool(interp.add(late, arrived)).is_false()
	var earlier := interp.delay_ms()
	interp.update(arrived + FRAME_SEC, FRAME_SEC)
	assert_int(interp.delay_ms()).is_greater(earlier)


func test_the_first_snapshot_starts_the_clock_even_after_a_stall() -> void:
	interp.update(NOW, FRAME_SEC)
	interp.add(_snap_at(100), NOW + Interpolator.STALL_SEC * 2)
	assert_int(interp.delay_ms()).is_equal(roundi(interp.delay_sec * 1000))


func test_a_startup_stall_burst_keeps_the_minimum_delay_and_zero_jitter() -> void:
	interp.update(NOW, FRAME_SEC)
	var after_stall := NOW + 0.3
	_add_burst(interp, 100, 10, after_stall)
	interp.update(after_stall, 0.3)
	var next_at := after_stall + GameTime.TICK_SEC
	interp.add(_snap_at(110), next_at)
	interp.update(next_at, GameTime.TICK_SEC)
	assert_int(interp.delay_ms()).is_equal(roundi(Interpolator.MIN_DELAY_SEC * 1000))
	assert_int(interp.jitter_ms()).is_equal(0)


func test_a_clock_reset_resets_the_delay_and_clears_old_transits() -> void:
	interp.add(_snap_at(100), NOW)
	interp.update(NOW, FRAME_SEC)
	# A late snapshot that pushes the delay up if kept past the reset.
	var late_at := NOW + GameTime.TICK_SEC + 0.1
	_step_to(interp, NOW, late_at)
	interp.add(_snap_at(101), late_at)
	interp.update(late_at, FRAME_SEC)
	assert_int(interp.delay_ms()).is_greater(roundi(Interpolator.MIN_DELAY_SEC * 1000))
	# A snapshot more than CLOCK_RESET_SEC ahead triggers a clock reset.
	var reset_at := late_at + GameTime.TICK_SEC
	_step_to(interp, late_at, reset_at)
	interp.add(_snap_at(120), reset_at)
	interp.update(reset_at, FRAME_SEC)
	_feed_steady(interp, 121, 10, reset_at + GameTime.TICK_SEC)
	assert_int(interp.delay_ms()).is_equal(roundi(Interpolator.MIN_DELAY_SEC * 1000))


func test_fixed_delay_stays_put() -> void:
	interp.fixed = true
	interp.delay_sec = 0.2
	_feed_steady(interp, 100, 10, NOW)
	assert_int(interp.delay_ms()).is_equal(200)
