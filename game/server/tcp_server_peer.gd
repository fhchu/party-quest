extends "res://net/framed_peer.gd"
## Browsers reach this through the relay, one TCP connection per player;
## bots and tests connect directly. Every connection must send an IDENTITY
## frame first before it is admitted as a peer.

var _server := TCPServer.new()
var _pending: Array[Conn] = []
var _conns: Dictionary[int, Conn] = {}
var _status := CONNECTION_DISCONNECTED


func _poll() -> void:
	while _server.is_connection_available():
		var tcp := _server.take_connection()
		if _refusing:
			tcp.disconnect_from_host()
			continue
		tcp.set_no_delay(true)
		var c := Conn.new()
		c.tcp = tcp
		_pending.append(c)
	var still_pending: Array[Conn] = []
	for c in _pending:
		c.tcp.poll()
		var alive := _pump_tcp(c.tcp, c.link, _on_pending_frame.bind(c))
		if c.rejected or not alive:
			if c.peer_id > 0:
				_drop(c.peer_id)
			else:
				c.tcp.disconnect_from_host()
		elif c.peer_id == 0:
			still_pending.append(c)
	_pending = still_pending
	for id: int in _conns.keys():
		var c: Conn = _conns[id]
		c.tcp.poll()
		if not _pump_tcp(c.tcp, c.link, _on_peer_frame.bind(id, c)) or c.rejected:
			_drop(id)


func _put_packet_script(packet: PackedByteArray) -> Error:
	# Godot's targets: > 0 one peer, 0 everyone, < 0 everyone but that peer.
	for id: int in _conns.keys():
		if _target > 0 and id != _target or _target < 0 and id == -_target:
			continue
		var c: Conn = _conns[id]
		c.link.unsent.append_array(_stream(_frame(c.link, packet)))
		_flush_tcp(c.tcp, c.link)
	return OK


func _disconnect_peer(peer: int, force: bool) -> void:
	var c: Conn = _conns.get(peer)
	if not c:
		return
	# Every unforced close sends what's queued first, so a reject's reason
	# still gets out. Input still unread when the socket closes would make it
	# send a reset instead, which can erase what was sent on the other end
	# before it's read, so that input is discarded.
	if not force:
		var unread := c.tcp.get_available_bytes()
		if unread > 0:
			c.tcp.get_partial_data(unread)
		_flush_tcp(c.tcp, c.link)
	_drop(peer)


func _close() -> void:
	for c in _pending:
		c.tcp.disconnect_from_host()
	_pending.clear()
	for c: Conn in _conns.values():
		c.tcp.disconnect_from_host()
	_conns.clear()
	_server.stop()
	_status = CONNECTION_DISCONNECTED


func _get_unique_id() -> int:
	return TARGET_PEER_SERVER


func _is_server() -> bool:
	return true


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return _status


func listen(port: int, bind_address: String) -> Error:
	var err := _server.listen(port, bind_address)
	if err == OK:
		_status = CONNECTION_CONNECTED
	return err


## The account ID vouched for [param peer_id], or empty if unknown.
func account_id_of(peer_id: int) -> String:
	var c: Conn = _conns.get(peer_id)
	return c.account_id if c else ""


func _on_pending_frame(frame: PackedByteArray, c: Conn) -> void:
	if c.rejected:
		return
	if c.peer_id > 0:
		_on_peer_frame(frame, c.peer_id, c)
		return
	if not _is_identity_frame(frame):
		c.rejected = true
		return
	var account_id := _identity_of(frame)
	if account_id.is_empty():
		c.rejected = true
		return
	var id := generate_unique_id()
	while id <= TARGET_PEER_SERVER or _conns.has(id):
		id = generate_unique_id()
	c.peer_id = id
	c.account_id = account_id
	c.link.unsent.append_array(_stream(_peer_id_frame(id)))
	_conns[id] = c
	peer_connected.emit(id)


func _on_peer_frame(frame: PackedByteArray, id: int, c: Conn) -> void:
	if c.rejected:
		return
	if _is_identity_kind(frame):
		c.rejected = true
		return
	_receive(frame, id, c.link)


func _drop(id: int) -> void:
	_conns[id].tcp.disconnect_from_host()
	_conns.erase(id)
	# Godot logs an error for each packet from a peer it no longer lists.
	_incoming.assign(_incoming.filter(func(p: Packet) -> bool: return p.from != id))
	peer_disconnected.emit(id)


class Conn:
	var tcp: StreamPeerTCP
	var link := Link.new()
	var peer_id := 0
	var account_id := ""
	var rejected := false
