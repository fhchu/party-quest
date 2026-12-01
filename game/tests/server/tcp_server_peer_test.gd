extends GdUnitTestSuite

const Frames := preload("res://net/frames.gd")
const TcpServerPeer := preload("res://server/tcp_server_peer.gd")

static var _next_port := 19600


func test_dropping_a_peer_discards_its_queued_packets() -> void:
	var peer: TcpServerPeer = auto_free(TcpServerPeer.new())
	var dropped := 5
	var kept := 6
	_queue_a_packet_from(peer, dropped)
	_queue_a_packet_from(peer, kept)
	peer._drop(dropped)
	assert_int(peer._get_available_packet_count()).is_equal(1)
	assert_int(peer._get_packet_peer()).is_equal(kept)


func test_valid_identity_admits_peer_and_records_account_id() -> void:
	var peer := _start_server()
	var connected: Array[int] = []
	peer.peer_connected.connect(func(id: int) -> void: connected.append(id))
	var tcp := _dial(_next_port - 1)
	_send_frame(tcp, Frames.make(Frames.Kind.IDENTITY, "acct-42".to_utf8_buffer()))
	assert_bool(await _until(peer, tcp, func() -> bool: return not connected.is_empty())).is_true()
	assert_str(peer.account_id_of(connected[0])).is_equal("acct-42")
	tcp.disconnect_from_host()
	peer.close()


func test_non_identity_first_frame_is_dropped() -> void:
	var peer := _start_server()
	var connected: Array[int] = []
	peer.peer_connected.connect(func(id: int) -> void: connected.append(id))
	var tcp := _dial(_next_port - 1)
	_send_frame(tcp, Frames.make(Frames.Kind.RELIABLE, PackedByteArray([1])))
	assert_bool(await _until(peer, tcp, func() -> bool:
		return tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED)).is_true()
	assert_array(connected).is_empty()
	peer.close()


func test_empty_identity_is_dropped() -> void:
	var peer := _start_server()
	var connected: Array[int] = []
	peer.peer_connected.connect(func(id: int) -> void: connected.append(id))
	var tcp := _dial(_next_port - 1)
	_send_frame(tcp, Frames.make(Frames.Kind.IDENTITY, PackedByteArray()))
	assert_bool(await _until(peer, tcp, func() -> bool:
		return tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED)).is_true()
	assert_array(connected).is_empty()
	peer.close()


func test_second_identity_drops_connected_peer() -> void:
	var peer := _start_server()
	var connected: Array[int] = []
	var disconnected: Array[int] = []
	peer.peer_connected.connect(func(id: int) -> void: connected.append(id))
	peer.peer_disconnected.connect(func(id: int) -> void: disconnected.append(id))
	var tcp := _dial(_next_port - 1)
	_send_frame(tcp, Frames.make(Frames.Kind.IDENTITY, "acct-1".to_utf8_buffer()))
	assert_bool(await _until(peer, tcp, func() -> bool: return not connected.is_empty())).is_true()
	_send_frame(tcp, Frames.make(Frames.Kind.IDENTITY, "acct-2".to_utf8_buffer()))
	assert_bool(await _until(peer, tcp, func() -> bool:
		return not disconnected.is_empty())).is_true()
	assert_str(peer.account_id_of(connected[0])).is_empty()
	tcp.disconnect_from_host()
	peer.close()


func _start_server() -> TcpServerPeer:
	var peer: TcpServerPeer = auto_free(TcpServerPeer.new())
	var port := _next_port
	_next_port += 1
	assert_int(peer.listen(port, "127.0.0.1")).is_equal(OK)
	return peer


func _dial(port: int) -> StreamPeerTCP:
	var tcp := StreamPeerTCP.new()
	assert_int(tcp.connect_to_host("127.0.0.1", port)).is_equal(OK)
	return tcp


func _send_frame(tcp: StreamPeerTCP, frame: PackedByteArray) -> void:
	var raw := Frames.prefixed(frame)
	while tcp.get_status() == StreamPeerTCP.STATUS_CONNECTING:
		tcp.poll()
	tcp.put_data(raw)


func _until(peer: TcpServerPeer, tcp: StreamPeerTCP, cond: Callable, timeout := 2.0) -> bool:
	var deadline := Time.get_ticks_msec() + timeout * 1000
	while not cond.call():
		if Time.get_ticks_msec() > deadline:
			return false
		peer.poll()
		tcp.poll()
		if tcp.get_available_bytes() > 0:
			tcp.get_partial_data(tcp.get_available_bytes())
		await get_tree().process_frame
	return true


## Connects peer [param id] to [param peer] and queues a packet from it.
func _queue_a_packet_from(peer: TcpServerPeer, id: int) -> void:
	var c := TcpServerPeer.Conn.new()
	c.tcp = StreamPeerTCP.new()
	peer._conns[id] = c
	peer._receive(Frames.make(Frames.Kind.RELIABLE, PackedByteArray([id])), id, c.link)
