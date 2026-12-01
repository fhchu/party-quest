extends GdUnitTestSuite
## The ping the HUD shows, and the debug overlay's RTT, loss and join-time math.

const DebugStats := preload("res://client/debug_stats.gd")
const Interpolator := preload("res://client/interpolator.gd")
const WorldView := preload("res://client/world_view.gd")

## Any time after the client started.
const NOW := 100.0

var stats: DebugStats


func before_test() -> void:
	stats = DebugStats.new()


func _text(now: float, connected := true, delay_sec := Interpolator.MIN_DELAY_SEC) -> String:
	var interpolator := Interpolator.new()
	interpolator.fixed = true
	interpolator.delay_sec = delay_sec
	return stats.text(now, connected, interpolator)


## Your own character at [param pos], its first slot's action
## [param slot_ticks] into being active.
func _own(pos: Vector2, slot_ticks: int) -> WorldView.Player:
	var own := WorldView.Player.new()
	own.pos = pos
	own.slot_ticks = PackedByteArray([slot_ticks])
	return own


## Times an RTT of [param ms] ending at [param now].
func _measure_rtt(now: float, ms: float) -> void:
	var start := now - ms / 1000.0
	stats.note_snapshot(start, 0, _own(Vector2.ZERO, 0))
	stats.note_input(start, Vector2.RIGHT)
	stats.note_snapshot(now, 0, _own(Vector2.RIGHT, 0))


func test_ping_averages_recent_samples_and_clears_on_drop() -> void:
	# Too old to count.
	stats.note_ping(NOW - DebugStats.AVERAGE_SEC * 2, 900.0)
	stats.note_ping(NOW - 1.0, 40.0)
	stats.note_ping(NOW, 60.0)
	assert_float(stats.ping_ms(NOW)).is_equal(50.0)
	stats.note_connection_lost()
	assert_float(stats.ping_ms(NOW)).is_equal(-1.0)


func test_rtt_measures_move_and_press_until_snapshot_answers() -> void:
	stats.note_snapshot(NOW - 1.0, 0, _own(Vector2.ZERO, 0))
	stats.note_input(NOW - 0.2, Vector2.RIGHT)
	# Still where it was: not an answer yet.
	stats.note_snapshot(NOW - 0.1, 0, _own(Vector2.ZERO, 0))
	stats.note_snapshot(NOW, 0, _own(Vector2.RIGHT, 0))
	assert_str(_text(NOW)).contains("RTT 200 ms")
	stats.note_connection_lost()
	stats.note_snapshot(NOW - 1.0, 0, _own(Vector2.ZERO, 0))
	stats.note_press(NOW - 0.3)
	stats.note_snapshot(NOW, 0, _own(Vector2.ZERO, 4))
	assert_str(_text(NOW)).contains("RTT 300 ms")


func test_rtt_and_ind_clear_when_stale_dropped_or_disconnected() -> void:
	_measure_rtt(NOW, 120.0)
	assert_str(_text(NOW)).contains("RTT 120 ms")
	assert_str(_text(NOW, false, 0.08)).contains("RTT -")
	assert_str(_text(NOW, false, 0.08)).contains("IND -")
	assert_str(_text(NOW + DebugStats.AVERAGE_SEC * 2)).contains("RTT -")
	# Dropping mid-timing discards the in-flight measurement.
	stats.note_snapshot(NOW - 1.0, 0, _own(Vector2.ZERO, 0))
	stats.note_input(NOW - 0.5, Vector2.RIGHT)
	stats.note_connection_lost()
	stats.note_snapshot(NOW - 0.2, 0, _own(Vector2.ZERO, 0))
	stats.note_snapshot(NOW, 0, _own(Vector2.RIGHT, 0))
	assert_str(_text(NOW)).contains("RTT -")


func test_loss_and_late_count_only_recent_frames() -> void:
	stats.note_frames(NOW - DebugStats.AVERAGE_SEC * 3, 0, 0, 0)
	stats.note_frames(NOW - DebugStats.AVERAGE_SEC * 2, 50, 50, 0)
	stats.note_frames(NOW - 1.0, 100, 50, 0)
	# From the window baseline (50, 50, 0): 98 received, 2 missed of which 1 was
	# late -> 1.0% lost, 1 late.
	stats.note_frames(NOW, 148, 52, 1)
	assert_str(_text(NOW)).contains("loss 1.0%  late 1")


func test_join_time_counts_from_the_page_starting_to_load() -> void:
	stats.page_loaded(NOW, 800.0)
	stats.note_joined(NOW + 1.5)
	assert_str(_text(NOW + 1.5)).contains("joined 2.3 s")
