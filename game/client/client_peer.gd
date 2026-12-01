extends "res://net/framed_peer.gd"
## Reports connected only once the server's first frame gives it a peer ID,
## as Godot's own WebSocket peer does.
##
## With [member lag] set, packets both ways and the connection's status wait
## in one queue, so a reject still arrives before the close that follows it.

const LagSimulator := preload("res://client/lag_simulator.gd")

## Set before connecting; null sends and receives at once.
var lag: LagSimulator

var _id := 0
## What Godot sees: [member _transport_status] once [member lag] lets it
## through.
var _status := CONNECTION_CONNECTING
var _transport_status := CONNECTION_CONNECTING
## The connection is gone, but Godot hasn't yet read every packet that came
## before; see [method _poll].
var _lost_pending := false
var _link := Link.new()
## When the last packet popped by Godot arrived, in local seconds.
var _last_packet_at := 0.0
## Arrival time for frames currently being read from the transport; 0 means
## stamp with [method _now] on delivery.
var _frame_at := 0.0


func _get_packet_script() -> PackedByteArray:
	_last_packet_at = _peek_incoming().arrived_at
	return super()


func _get_unique_id() -> int:
	return _id


func _is_server() -> bool:
	return false


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return _status


func _disconnect_peer(peer: int, _force: bool) -> void:
	if peer == TARGET_PEER_SERVER:
		close()


# The queue is flushed even once the transport is gone, so a lost
# connection is reported after what arrived before it.
func _poll() -> void:
	if _transport_status != CONNECTION_DISCONNECTED:
		_poll_transport()
	if lag:
		lag.flush(_now(), func() -> bool: return _transport_status == CONNECTION_CONNECTED)
	# Godot drops the packets it hasn't read once it sees the peer gone, and
	# reads them only after this poll, so a reject that came just before the
	# close waits here a poll.
	if _lost_pending and _get_available_packet_count() == 0:
		_lost_pending = false
		var was := _status
		_status = CONNECTION_DISCONNECTED
		if was == CONNECTION_CONNECTED:
			peer_disconnected.emit(TARGET_PEER_SERVER)


func _put_packet_script(packet: PackedByteArray) -> Error:
	if _status != CONNECTION_CONNECTED:
		return ERR_UNCONFIGURED
	# Framed now, so sequence numbers follow the order of sends.
	var send := _send_frame.bind(_frame(_link, packet), _mode)
	if lag:
		lag.outgoing(_now(), send)
	else:
		send.call()
	return OK


func _close() -> void:
	drop_delayed()
	_close_transport()
	_transport_status = CONNECTION_DISCONNECTED
	_status = CONNECTION_DISCONNECTED


## Ordered frames from the server kept on this connection; see
## [method frames_missed] and [method frames_late].
func frames_received() -> int:
	return _link.frames_received


## Ordered frames skipped over by a newer one, late ones included.
func frames_missed() -> int:
	return _link.frames_missed


## Ordered frames dropped for arriving after a newer one.
func frames_late() -> int:
	return _link.frames_late


## Drops whatever [member lag] still holds.
func drop_delayed() -> void:
	if lag:
		lag.clear()


## When the last packet Godot read arrived, in local seconds.
func last_packet_at() -> float:
	return _last_packet_at


func _deliver(packet: Packet) -> void:
	var at := _frame_at
	_after_lag(func() -> void:
			packet.arrived_at = _now() if lag or at == 0.0 else at
			_incoming.append(packet))


## Reads what the transport received, passing each frame to [method _on_frame]
## and calling [method _lost] once it's gone.
func _poll_transport() -> void:
	pass


## Sends one [param frame], with the transfer mode it was framed with.
func _send_frame(_frame_bytes: PackedByteArray, _frame_mode: TransferMode) -> void:
	pass


func _close_transport() -> void:
	pass


func _on_frame(frame: PackedByteArray) -> void:
	if _transport_status == CONNECTION_CONNECTING:
		# Nothing else is sent before the peer ID.
		if _is_peer_id_frame(frame):
			_transport_status = CONNECTION_CONNECTED
			var id := _peer_id_of(frame)
			_after_lag(func() -> void:
					_id = id
					_status = CONNECTION_CONNECTED
					peer_connected.emit(TARGET_PEER_SERVER))
	elif _transport_status == CONNECTION_CONNECTED and not _is_peer_id_frame(frame):
		_receive(frame, TARGET_PEER_SERVER, _link)


func _lost() -> void:
	_transport_status = CONNECTION_DISCONNECTED
	_after_lag(func() -> void: _lost_pending = true)


func _after_lag(f: Callable) -> void:
	if lag:
		lag.incoming(_now(), f)
	else:
		f.call()


func _now() -> float:
	return Time.get_ticks_usec() / 1_000_000.0
