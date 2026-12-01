extends GdUnitTestSuite
## Gold from won runs: who earns it at the run's end, and what clients see.

const Seat := preload("res://server/seat.gd")
const LobbyDriver := preload("res://tests/server/lobby_driver.gd")
const WorldState := preload("res://sim/world_state.gd")
const WorldLoader := preload("res://sim/world_loader.gd")
const Item := preload("res://shared/data/item.gd")
const Items := preload("res://shared/data/items.gd")

const GOLD: Item = preload("res://shared/data/items/item_gold.tres")
const ITEMS: Items = preload("res://shared/data/items.tres")

## Unlike the real run's, so a payout read from anywhere else shows.
const WIN_GOLD := 7

var d: LobbyDriver
var _real_win_gold := 0
## The real run's data, pinned for each test. A variable, since a property
## can't be set through a constant.
var _run_setup: Resource = WorldLoader.LEVELS.runs[0]


func before_test() -> void:
	d = LobbyDriver.new()
	_real_win_gold = _run_setup.win_gold
	_run_setup.win_gold = WIN_GOLD


func after_test() -> void:
	_run_setup.win_gold = _real_win_gold


func test_a_won_run_pays_active_and_away_seats_not_dropped_or_spectators() -> void:
	var seats := d.start_with(["a", "b", "c"])
	var active := seats[0]
	var dropped := seats[1]
	var away := seats[2]
	var spectator := d.join("d")
	assert_int(spectator.participation).is_equal(Seat.Participation.SPECTATING)
	d.lobby.drop(dropped)
	d.lobby.set_away(away, true)
	assert_int(away.connection).is_equal(Seat.Connection.AWAY)
	d.lobby.end_run(WorldState.Outcome.WON)
	assert_int(_gold_of(active)).is_equal(WIN_GOLD)
	assert_int(_gold_of(away)).is_equal(WIN_GOLD)
	assert_int(_gold_of(dropped)).is_equal(0)
	assert_int(_gold_of(spectator)).is_equal(0)
	var state := d.lobby.state()
	var gold_index := ITEMS.items.find(GOLD)
	assert_int(state.find_seat(active.player_id).inventory.get(gold_index, 0)).is_equal(WIN_GOLD)
	assert_bool(state.find_seat(dropped.player_id).inventory.has(gold_index)).is_false()


func test_a_rejoined_seat_earns_and_gold_adds_up_over_runs() -> void:
	var b := d.start_with(["a", "b"])[1]
	d.lobby.drop(b)
	assert_object(d.join("b")).is_same(b)
	d.lobby.end_run(WorldState.Outcome.WON)
	assert_int(_gold_of(b)).is_equal(WIN_GOLD)
	d.finish_result()
	d.lobby.set_ready(d.lobby.seat_of_session("a"), true)
	d.lobby.set_ready(b, true)
	assert_bool(d.lobby.start_run(0)).is_true()
	d.lobby.end_run(WorldState.Outcome.WON)
	# Two runs' WIN_GOLD 7.
	assert_int(_gold_of(b)).is_equal(14)


func test_a_lost_run_pays_nothing() -> void:
	var a := d.start_with(["a"])[0]
	d.lobby.end_run(WorldState.Outcome.LOST)
	assert_int(_gold_of(a)).is_equal(0)


func _gold_of(seat: Seat) -> int:
	return seat.player_data.quantity_of(GOLD.id)
