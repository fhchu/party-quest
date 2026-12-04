extends RefCounted
## What the client knows of the game, apart from its connection: the lobby,
## the world it draws, your seat and your input. It never touches the
## network or the clock; client.gd hands it each message once it's decoded
## and queued, with the time.

const Snapshot := preload("res://net/snapshot.gd")
const SnapshotCodec := preload("res://net/snapshot_codec.gd")
const LobbyState := preload("res://net/lobby_state.gd")
const Interpolator := preload("res://client/interpolator.gd")
const WorldView := preload("res://client/world_view.gd")
const GameView := preload("res://client/game_view.gd")
const ClientLoader := preload("res://client/client_loader.gd")
const DebugStats := preload("res://client/debug_stats.gd")
const InputState := preload("res://client/input_state.gd")

## Your seat; 0 before the server names it.
var player_id := 0
## Each input action's presses since the welcome, by its number: the server
## counts from scratch per connection.
var press_counts := PackedInt32Array()
var interpolator := Interpolator.new()
## Null until the server sends it. Kept while reconnecting, so the last
## picture stays up; cleared when turned away.
var lobby: LobbyState
## What's drawn: blended from two snapshots. Null before the first; frozen
## while reconnecting.
var drawn: WorldView
## Measured always: the HUD shows its ping, and the debug overlay the rest
## with [member show_debug].
var debug := DebugStats.new()
var show_debug := false

## How you've been playing, for the prompts.
var input_state := InputState.new()
## Whether you could act last frame, and in which phase and world, to tell
## when you get control back.
var _could_act := false
var _acting_in := Vector2i(-1, -1)
var _cached_view := GameView.new()
var _lobby_view_stale := true
var _last_connected := false


## Whether seat [param my_id] has a character it can move right now: in the
## lobby, connected, not spectating, and not in the result. Death will join
## these.
static func can_act(in_lobby: LobbyState, my_id: int, connected: bool) -> bool:
	if not in_lobby or not connected or in_lobby.phase == LobbyState.Phase.RESULT:
		return false
	var mine := in_lobby.find_seat(my_id)
	return mine != null and mine.participation != LobbyState.Participation.SPECTATING


## The screen for seat [param my_seat] in [param in_lobby] (null before the
## first lobby state), drawing [param world]. [param connected] is whether
## the client holds a live connection that the server has welcomed.
## Its prompts are left empty; [method view] fills them from [InputState].
static func build_view(
		in_lobby: LobbyState, my_seat: int, world: WorldView, connected: bool) -> GameView:
	var out := GameView.new()
	out.my_id = my_seat
	out.world = world
	if not in_lobby:
		out.notice = GameView.CONNECTING_TEXT
		return out
	out.in_lobby = true
	out.waiting_for_ready = in_lobby.phase == LobbyState.Phase.TOWN and not in_lobby.all_ready
	out.level_select_open = in_lobby.level_select_open
	out.level_cursor = in_lobby.cursor
	if not connected:
		out.notice = GameView.RECONNECTING_TEXT
	elif in_lobby.phase == LobbyState.Phase.RESULT:
		out.notice = (GameView.WON_TEXT if in_lobby.outcome == LobbyState.Outcome.WON
				else GameView.LOST_TEXT)
	var ticks := world.run_ticks_left if world else WorldView.NO_TIMER
	# The lobby state says RUN a moment before the first run snapshot is
	# drawn, and town's snapshots carry no timer.
	if in_lobby.phase == LobbyState.Phase.RUN and ticks != WorldView.NO_TIMER:
		out.timer_text = format_time(ticks)
	var mine := in_lobby.find_seat(my_seat)
	if mine:
		out.is_ready = mine.participation == LobbyState.Participation.READY
		out.gold_text = GameView.GOLD_TEXT % mine.inventory.get(ClientLoader.gold_index, 0)
		for item in mine.slot_items:
			out.item_slots.append(_item_slot(item))
	for seat in in_lobby.seats:
		out.slot_looks[seat.id] = Array(seat.slot_items).map(_item_look)
		var card := GameView.Card.new()
		card.id = seat.id
		card.status_text = status_text(seat, in_lobby.phase)
		card.health = health_of(seat, world)
		card.max_health = ClientLoader.player_max_health
		card.bar_green = (seat.participation == LobbyState.Participation.READY
				if in_lobby.phase == LobbyState.Phase.TOWN
				else seat.participation != LobbyState.Participation.SPECTATING)
		card.disconnected = (seat.connection == LobbyState.Connection.DROPPED
				or seat.id == my_seat and not connected)
		out.cards.append(card)
	return out


## Unpacks wire snapshot [param bytes] directly into a WorldView; null if
## [param bytes] don't hold a whole snapshot.
static func unpack_world_view(bytes: PackedByteArray) -> WorldView:
	var out := WorldView.new()
	var ok := SnapshotCodec.unpack_into(
			bytes,
			func(tick: int, layout_number: int, door_bits: int, room_cleared: bool,
					graphics_seed: int, run_ticks_left: int) -> void:
				out.tick = tick
				if run_ticks_left != Snapshot.NO_TIMER:
					out.run_ticks_left = run_ticks_left
				out.layout_number = layout_number
				out.door_bits = door_bits
				out.room_cleared = room_cleared
				out.graphics_seed = graphics_seed,
			func(id: int, pos: Vector2, facing: Vector2, health: int, connected: bool,
					invulnerable: bool, slot_ticks: PackedByteArray) -> void:
				var p := WorldView.Player.new()
				p.id = id
				p.pos = pos
				p.facing = facing
				p.slot_ticks = slot_ticks
				p.connected = connected
				p.health = health
				p.invulnerable = invulnerable
				out.players.append(p),
			func(id: int, pos: Vector2, facing: Vector2, unit_type: int,
					ticks_since_struck: int, charge_windup_ticks_left: int,
					fade_ticks_left: int) -> void:
				var d := WorldView.Unit.new()
				d.id = id
				d.pos = pos
				d.facing = facing
				d.ticks_since_struck = ticks_since_struck
				d.unit_type = unit_type
				d.charge_windup_ticks_left = charge_windup_ticks_left
				d.fade_ticks_left = fade_ticks_left
				out.units.append(d),
			func(id: int, pos: Vector2, radius: float) -> void:
				var s := WorldView.Projectile.new()
				s.id = id
				s.pos = pos
				s.radius = radius
				out.projectiles.append(s))
	return out if ok else null


## Minutes and seconds, rounded up, so 0:00 shows only once time is up.
static func format_time(ticks_left: int) -> String:
	var sec := ceili(GameTime.seconds(ticks_left))
	return "%d:%02d" % [floori(sec / 60.0), sec % 60]


## What [param seat]'s bar says: spectating for a late joiner, ready or not
## in town, nothing otherwise.
static func status_text(seat: LobbyState.Seat, phase: LobbyState.Phase) -> String:
	if seat.participation == LobbyState.Participation.SPECTATING:
		return GameView.SPECTATING_TEXT
	if phase == LobbyState.Phase.TOWN:
		return (GameView.READY_TEXT if seat.participation == LobbyState.Participation.READY
				else GameView.NOT_READY_TEXT)
	return ""


## [param seat]'s bar fill: full for a late joiner (no character) and before
## the first snapshot, else its health in [param world].
static func health_of(seat: LobbyState.Seat, world: WorldView) -> int:
	if seat.participation == LobbyState.Participation.SPECTATING:
		return ClientLoader.player_max_health
	var p: WorldView.Player = world.find_player(seat.id) if world else null
	return p.health if p else ClientLoader.player_max_health


## How to draw item number [param item]; null for
## [constant LobbyState.NO_ITEM].
static func _item_look(item: int) -> ClientLoader.ItemLook:
	return null if item == LobbyState.NO_ITEM else ClientLoader.item_looks[item]


## What a slot holding item number [param item] shows; null for
## [constant LobbyState.NO_ITEM].
static func _item_slot(item: int) -> GameView.ItemSlot:
	var look := _item_look(item)
	if not look:
		return null
	var out := GameView.ItemSlot.new()
	out.display_name = look.display_name
	out.icon = look.icon
	return out


## [param interp_fixed] gives a fixed drawing delay of [param interp_sec]
## instead of one that adapts. [param input_action_count] is how many input
## actions it counts presses of.
func _init(interp_fixed: bool, interp_sec: float, input_action_count: int) -> void:
	press_counts.resize(input_action_count)
	interpolator.fixed = interp_fixed
	if interp_fixed:
		interpolator.delay_sec = interp_sec


## [param now] is when the welcome came.
func welcomed(id: int, now: float) -> void:
	player_id = id
	press_counts.fill(0)
	_lobby_view_stale = true
	debug.note_joined(now)


func lobby_received(state: LobbyState) -> void:
	lobby = state
	# A freed lobby seat moves everyone after it down one.
	if state.you:
		player_id = state.you
	_lobby_view_stale = true


## Returns whether [param bytes] unpacked and was accepted: false for invalid
## bytes or a snapshot older than what's already in. [param now] is when the
## client saw it; [param arrived_at] is when it arrived off the network.
func snapshot_received(bytes: PackedByteArray, now: float, arrived_at: float) -> bool:
	var arrived := unpack_world_view(bytes)
	if not arrived or not interpolator.add(arrived, arrived_at):
		return false
	var own: WorldView.Player = null
	for p in arrived.players:
		if p.id == player_id:
			own = p
	debug.note_snapshot(now, bytes.size(), own)
	return true


## The server turned this client away for good.
func rejected() -> void:
	lobby = null
	drawn = null
	_lobby_view_stale = true
	debug.note_connection_lost()


## The connection is gone and a new one is coming; the last picture stays.
func connection_lost() -> void:
	interpolator.reset()
	_lobby_view_stale = true
	debug.note_connection_lost()


func input_action_pressed(index: int, now: float) -> void:
	press_counts[index] += 1
	debug.note_press(now)


## [param move] went to the server, as it does every tick and on each change.
func input_sent(now: float, move: Vector2) -> void:
	if move != Vector2.ZERO:
		input_state.moved(now)
	debug.note_input(now, move)


func ping_measured(now: float, ms: float) -> void:
	debug.note_ping(now, ms)


## The connection's running totals of snapshots received, missed and late.
func frames_counted(now: float, received: int, missed: int, late: int) -> void:
	debug.note_frames(now, received, missed, late)


func update(now: float, delta: float) -> void:
	interpolator.update(now, delta)
	# Nothing new while reconnecting: the last picture stays.
	var latest := interpolator.view(now)
	if latest:
		drawn = latest


## The screen for this frame. [param connected] is whether the client holds
## a live connection that the server has welcomed. A [param notice] means the
## client can't play, and the screen shows only it. Call it every frame: it
## also notices when you get control back.
func view(now: float, connected: bool, notice := "") -> GameView:
	var can_act_now := can_act(lobby, player_id, connected)
	_note_control(can_act_now)
	var out: GameView
	if notice:
		out = GameView.only_notice(notice)
	else:
		if _lobby_view_stale or connected != _last_connected:
			_rebuild_lobby_view(connected)
		out = _cached_view
		out.world = drawn
		var ticks := drawn.run_ticks_left if drawn else WorldView.NO_TIMER
		out.timer_text = (format_time(ticks)
				if lobby and lobby.phase == LobbyState.Phase.RUN and ticks != WorldView.NO_TIMER
				else "")
		if lobby:
			for i in lobby.seats.size():
				out.cards[i].health = health_of(lobby.seats[i], drawn)
		out.prompts = input_state.prompts(now, can_act_now, out.level_select_open)
	out.fps_text = GameView.FPS_TEXT % Engine.get_frames_per_second()
	var ping_ms := debug.ping_ms(now)
	out.ping_text = GameView.PING_TEXT % roundi(ping_ms) if connected and ping_ms >= 0 else ""
	out.debug_text = debug.text(now, connected, interpolator) if show_debug else ""
	return out


func _rebuild_lobby_view(connected: bool) -> void:
	_cached_view = build_view(lobby, player_id, drawn, connected)
	_lobby_view_stale = false
	_last_connected = connected


## Tells [member input_state] whenever you get control of a character
## back. [param can_act_now] is [method can_act] for this frame.
func _note_control(can_act_now: bool) -> void:
	var where := Vector2i(lobby.phase if lobby else -1, drawn.layout_number if drawn else -1)
	if can_act_now and (not _could_act or where != _acting_in):
		input_state.control_regained()
	_could_act = can_act_now
	_acting_in = where
