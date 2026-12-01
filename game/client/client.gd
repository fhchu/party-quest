extends Node
## Connects to the game server, sends input every tick, and hands the world
## and the UI to GameRenderer. Drawing happens between two snapshots, as far in
## the past as the Interpolator decides. While reconnecting, the last picture
## stays frozen. Options are listed in README.md.

## Connection handlers check the state, so a late or stale event is ignored.
## JOINING: hello sent, waiting for welcome or reject. AWAY: tab hidden, so
## no snapshots come. REJECTED is final.
enum State {
	CONNECTING,
	JOINING,
	PLAYING,
	AWAY,
	RETRY_WAIT,
	REJECTED,
	UNSUPPORTED,
}

const Net := preload("res://net/net.gd")
const Protocol := preload("res://net/protocol.gd")
const ClientPeer := preload("res://client/client_peer.gd")
const TcpClientPeer := preload("res://client/tcp_client_peer.gd")
const WebAuth := preload("res://client/web_auth.gd")
const WebTransportPeer := preload("res://client/web_transport_peer.gd")
const Snapshot := preload("res://net/snapshot.gd")
const LobbyState := preload("res://net/lobby_state.gd")
const Options := preload("res://client/options.gd")
const ClientState := preload("res://client/client_state.gd")
const GameView := preload("res://client/game_view.gd")
const LagSimulator := preload("res://client/lag_simulator.gd")
const GameRenderer := preload("res://client/game_renderer.gd")
const GameRendererScene := preload("res://client/game_renderer.tscn")
const InputReader := preload("res://client/input_reader.gd")

## The input actions this client reports to the server, by their numbers in
## Protocol.InputAction. At most Protocol.INPUT_ACTION_COUNT.
const INPUT_ACTIONS: Dictionary[int, StringName] = {
	Protocol.InputAction.USE_ITEM_1: &"use_item_1",
	Protocol.InputAction.USE_ITEM_2: &"use_item_2",
	Protocol.InputAction.MOVE_UP: &"move_up",
	Protocol.InputAction.MOVE_LEFT: &"move_left",
	Protocol.InputAction.MOVE_DOWN: &"move_down",
	Protocol.InputAction.MOVE_RIGHT: &"move_right",
}
# Reconnect waits double from the first to the max: a blip reconnects almost
# at once, and a down server isn't flooded.
const RETRY_FIRST_SEC := 0.5
const RETRY_MAX_SEC := 5.0
## Often enough to keep the debug overlay's ping current.
const PING_EVERY_SEC := 1.0
## The client reconnects after this long without a snapshot, to catch sockets
## that died without closing. Many snapshot intervals, so a hiccup doesn't
## trip it, while a dead connection is still replaced quickly.
const STALE_AFTER_SEC := 3.0
## The client starts over after this long connecting, or this long joining
## without a welcome. Leaves room for testing with ?lag=3000, where joining
## alone waits 3 s (hello and welcome each wait half a round trip).
const JOIN_TIMEOUT_SEC := 6.0
## 128 random bits for direct desktop TCP connections; web accounts come from
## the relay's HttpOnly cookie.
const ACCOUNT_ID_BYTES := 16
## The middle line once the server turns this client away, one per
## [enum Protocol.RejectReason].
const REJECTED_TEXTS := {
	Protocol.RejectReason.VERSION: "The game was updated. Reload the page.",
	Protocol.RejectReason.FULL: "Can't join: lobby is full",
	Protocol.RejectReason.DUPLICATE_ACCOUNT: "You're playing in another tab.",
}
## The middle line when this browser can't run the game. The relay's
## noBrotliText is the same, so players get one message whichever check
## fails.
const UNSUPPORTED_BROWSER_TEXT := (
		"Your browser is incompatible. Try using an updated version of Google Chrome.")

var net: Net
var options: Options

var _url: String
var _account_id: String
var _web_auth := WebAuth.new()
## Kept so the JavaScript listener stays alive.
var _visibility_cb: JavaScriptObject

var _state := State.CONNECTING
var _state_since := 0.0
var _retry_delay := RETRY_FIRST_SEC
var _retry_at := 0.0
## Set when the state becomes REJECTED.
var _reject_reason: Protocol.RejectReason
var _client_state: ClientState

var _last_snap_at := 0.0
var _next_ping_at := 0.0
# What was last sent to the server, to send a change the frame it happens.
## Each axis -1 to 1, as [method _read_move] reads it.
var _sent_move := Vector2.ZERO
## A bit per input action held, as [method _read_held_bits] reads them.
var _sent_held_bits := 0
## Whether you could act last frame, over the level select counting as not.
var _was_in_control := false

var _game_renderer: GameRenderer = GameRendererScene.instantiate()
var _input_reader := InputReader.new(INPUT_ACTIONS)


func _ready() -> void:
	_url = options.url if options.url else _default_url()
	_account_id = Crypto.new().generate_random_bytes(ACCOUNT_ID_BYTES).hex_encode()
	_client_state = ClientState.new(
			options.interp_fixed, options.interp_sec, INPUT_ACTIONS.size())
	if OS.has_feature("web"):
		_visibility_cb = JavaScriptBridge.create_callback(_on_visibility_change)
		JavaScriptBridge.get_interface("document").addEventListener(
				"visibilitychange", _visibility_cb)
	add_child(_game_renderer)
	_game_renderer.level_tapped.connect(_on_level_tapped)
	add_child(_input_reader)
	_input_reader.input_action_pressed.connect(_on_input_action_pressed)
	_input_reader.key_pressed.connect(_client_state.input_state.key_pressed)
	_input_reader.screen_touched.connect(_client_state.input_state.screen_touched)
	if options.dev:
		_show_debug()

	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_lost)
	multiplayer.server_disconnected.connect(_on_lost)
	net.welcomed.connect(_on_welcomed)
	net.rejected.connect(_on_rejected)
	net.snapshot_received.connect(_on_snapshot)
	net.pong_received.connect(_on_pong)
	net.lobby_state_received.connect(_on_lobby_state)
	_connect()


func _process(delta: float) -> void:
	var now := _now()
	if _state == State.CONNECTING and _web_auth.is_pending():
		var reply := _web_auth.poll()
		if reply:
			_on_web_auth(reply)
	# A change goes out at once instead of waiting up to a tick.
	if _state == State.PLAYING and (
			_read_move() != _sent_move or _read_held_bits() != _sent_held_bits):
		_send_input()
	_check_connection(now)
	_client_state.update(now, delta)
	_update_screens(now)


## Every tick as well as on each change, since the server stops a player
## whose input goes silent (INPUT_SILENCE_SEC in server/lobby.gd).
func _physics_process(_delta: float) -> void:
	if _state == State.PLAYING:
		_send_input()


func _on_level_tapped(level: int) -> void:
	if _state == State.PLAYING:
		net.choose_level.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, level)


func _on_input_action_pressed(index: int) -> void:
	_client_state.input_action_pressed(index, _now())
	if _state == State.PLAYING:
		_send_input()


## Turns on the debug overlay and gives it what only the client knows.
func _show_debug() -> void:
	_client_state.show_debug = true
	var debug := _client_state.debug
	var lag := _new_lag()
	if lag:
		debug.sim_lag_ms = int(lag.lag_sec * 2 * 1000)
		debug.sim_jitter_ms = int(lag.jitter_sec * 1000)
	# Without the game path, which testers mistook for a page to visit.
	debug.server = _url.trim_suffix(Protocol.GAME_PATH)
	if OS.has_feature("web"):
		debug.page_loaded(_now(), JavaScriptBridge.get_interface("performance").now())


func _default_url() -> String:
	if not OS.has_feature("web"):
		return "tcp://127.0.0.1:%d" % Protocol.GAME_PORT
	# An https page came from the relay itself, so the relay is at the page's
	# host and port. An http page is local testing, with the relay on its own
	# port.
	var location := JavaScriptBridge.get_interface("location")
	if location.protocol == "https:":
		return "https://%s%s" % [location.host, Protocol.GAME_PATH]
	return "https://%s:%d%s" % [location.hostname, Protocol.RELAY_PORT, Protocol.GAME_PATH]


## The relay's GET /api/me URL, matching the page's scheme (http on local
## self-signed dev, https in production and LAN).
func _me_url() -> String:
	var is_https: bool = JavaScriptBridge.get_interface("location").protocol == "https:"
	var scheme := "https" if is_https else "http"
	var host := _url.trim_prefix("https://").get_slice("/", 0)
	return "%s://%s%s" % [scheme, host, WebAuth.ME_PATH]


## An http:// page means local testing, where the relay's certificate is
## self-signed and trusted by a hash fetched from it.
func _cert_hash_url() -> String:
	if JavaScriptBridge.get_interface("location").protocol == "https:":
		return ""
	var host := _url.trim_prefix("https://").get_slice("/", 0)
	return "http://%s/cert-hash" % host


func _now() -> float:
	return Time.get_ticks_usec() / 1_000_000.0


func _tab_hidden() -> bool:
	return OS.has_feature("web") and JavaScriptBridge.get_interface("document").hidden


# Connection lifecycle

## Times out a connection that never got its welcome or stopped sending
## snapshots, retries when the wait is up, and pings for the round trip.
func _check_connection(now: float) -> void:
	match _state:
		State.CONNECTING, State.JOINING:
			if now - _state_since > JOIN_TIMEOUT_SEC:
				_client_state.debug.status = "no welcome, reconnecting"
				_schedule_retry()
		State.RETRY_WAIT:
			if now >= _retry_at:
				_connect()
		State.PLAYING:
			if now - _last_snap_at > STALE_AFTER_SEC:
				_client_state.debug.status = "no snapshots, reconnecting"
				_schedule_retry()
			elif now >= _next_ping_at:
				_next_ping_at = now + PING_EVERY_SEC
				net.ping.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, now)


func _set_state(state: State) -> void:
	_state = state
	_state_since = _now()


func _connect() -> void:
	_set_state(State.CONNECTING)
	_client_state.debug.status = "connecting"
	if OS.has_feature("web"):
		if not WebTransportPeer.is_supported():
			# Retrying can't help, so stop with a reason the player can read.
			_set_state(State.UNSUPPORTED)
			_client_state.debug.status = UNSUPPORTED_BROWSER_TEXT
			return
		_web_auth.start(_me_url())
		return
	var address := _url.trim_prefix("tcp://")
	var peer := TcpClientPeer.new()
	var err := peer.connect_to(
			address.get_slice(":", 0), int(address.get_slice(":", 1)), _account_id)
	if err != OK:
		_client_state.debug.status = "connect error: %s" % error_string(err)
		_schedule_retry()
		return
	peer.lag = _new_lag()
	multiplayer.multiplayer_peer = peer


func _on_web_auth(reply: WebAuth.Reply) -> void:
	if not reply.ok:
		_client_state.debug.status = "auth error: %d" % reply.status
		_schedule_retry()
		return
	var peer := WebTransportPeer.new()
	var err := peer.connect_to("%s?ticket=%s" % [_url, reply.ticket], _cert_hash_url())
	if err != OK:
		_client_state.debug.status = "connect error: %s" % error_string(err)
		_schedule_retry()
		return
	peer.lag = _new_lag()
	multiplayer.multiplayer_peer = peer


func _on_connected() -> void:
	if _state != State.CONNECTING:
		return
	_set_state(State.JOINING)
	_client_state.debug.status = "connected, waiting for welcome"
	net.hello.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, Protocol.build_id())


func _on_welcomed(player_id: int) -> void:
	if _state != State.JOINING:
		return
	_client_state.welcomed(player_id, _now())
	_set_state(State.PLAYING)
	_client_state.debug.status = "player %d" % player_id
	# A good connection starts the backoff over.
	_retry_delay = RETRY_FIRST_SEC
	_last_snap_at = _now()
	# The server starts every connection as not away.
	if _tab_hidden():
		_go_away()


func _on_rejected(reason: Protocol.RejectReason) -> void:
	if _state not in [State.JOINING, State.PLAYING, State.AWAY]:
		return
	_set_state(State.REJECTED)
	_reject_reason = reason
	_client_state.rejected()
	_client_state.debug.status = "rejected: %s" % Protocol.RejectReason.find_key(reason)


func _on_lost() -> void:
	if _state == State.REJECTED or _state == State.RETRY_WAIT:
		return
	_client_state.debug.status = "connection lost"
	_schedule_retry()


func _schedule_retry() -> void:
	_web_auth.cancel()
	_set_state(State.RETRY_WAIT)
	_retry_at = _now() + _retry_delay
	_retry_delay = minf(_retry_delay * 2, RETRY_MAX_SEC)
	_client_state.connection_lost()
	_close_peer()


## Tells the server when the tab is hidden or shown. JavaScript calls this
## even while Chrome pauses the game loop in a hidden tab. Under simulated
## lag the message waits in the queue, which only drains while the loop runs.
func _on_visibility_change(_args: Array) -> void:
	var tab_hidden := _tab_hidden()
	if tab_hidden and _state == State.PLAYING:
		_go_away()
	elif not tab_hidden and _state == State.AWAY:
		_set_state(State.PLAYING)
		# Don't let the stale check reconnect over the gap.
		_last_snap_at = _now()
		if _online():
			net.set_away.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, false)


func _go_away() -> void:
	_set_state(State.AWAY)
	(multiplayer.multiplayer_peer as ClientPeer).drop_delayed()
	net.set_away.rpc_id(MultiplayerPeer.TARGET_PEER_SERVER, true)


func _close_peer() -> void:
	if multiplayer.multiplayer_peer is ClientPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _online() -> bool:
	var peer := multiplayer.multiplayer_peer
	return (peer is ClientPeer
			and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED)


## Simulated lag is for local testing: a release build, like the hosted
## one, never delays messages. Null for none.
func _new_lag() -> LagSimulator:
	if not OS.is_debug_build() or (options.lag_sec == 0.0 and options.jitter_sec == 0.0):
		return null
	return LagSimulator.new(options.lag_sec, options.jitter_sec)


# Snapshots

func _on_snapshot(snap: Snapshot) -> void:
	var now := _now()
	var peer := multiplayer.multiplayer_peer as ClientPeer
	_client_state.frames_counted(
			now, peer.frames_received(), peer.frames_missed(), peer.frames_late())
	if not _client_state.snapshot_received(snap, now, peer.last_packet_at()):
		return
	_last_snap_at = now


func _on_pong(sent_at: float) -> void:
	var now := _now()
	_client_state.ping_measured(now, (now - sent_at) * 1000.0)


func _read_move() -> Vector2:
	return Input.get_vector("move_left", "move_right", "move_up", "move_down")


## A bit per input action held, by its number in [constant INPUT_ACTIONS].
func _read_held_bits() -> int:
	var out := 0
	for i: int in INPUT_ACTIONS:
		if Input.is_action_pressed(INPUT_ACTIONS[i]):
			out |= 1 << i
	return out


func _send_input() -> void:
	var move := _read_move()
	_client_state.input_sent(_now(), move)
	_sent_move = move
	_sent_held_bits = _read_held_bits()
	net.send_input(move, _client_state.press_counts, _sent_held_bits)


# The lobby and its screens

func _on_lobby_state(state: LobbyState) -> void:
	if _state != State.PLAYING and _state != State.AWAY:
		return
	_client_state.lobby_received(state)


## Draws the screen from what the client knows, or the reason it can't
## play.
func _update_screens(now: float) -> void:
	var welcomed := _state == State.PLAYING or _state == State.AWAY
	var notice := ""
	match _state:
		State.UNSUPPORTED:
			notice = UNSUPPORTED_BROWSER_TEXT
		State.REJECTED:
			notice = REJECTED_TEXTS[_reject_reason]
	var view := _client_state.view(now, welcomed, notice)
	# The action prompts show exactly while you can act.
	_release_input_on_control_loss(
			view.prompts.action_prompt != GameView.ActionPrompt.NONE
			and not view.level_select_open)
	_game_renderer.render(view)


## Releases every input action when you lose control ([param in_control]
## turns false). A touch button hidden while held never sends button_up,
## since it never has focus, so its action would otherwise stay held.
func _release_input_on_control_loss(in_control: bool) -> void:
	if _was_in_control and not in_control:
		for i: int in INPUT_ACTIONS:
			Input.action_release(INPUT_ACTIONS[i])
	_was_in_control = in_control
