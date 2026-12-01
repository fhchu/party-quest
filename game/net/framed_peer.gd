extends MultiplayerPeerExtension
## Base of every game transport.

const Frames := preload("res://net/frames.gd")

## More unsent data than this means the other end stopped reading: far more
## than a slow but working link falls behind.
const MAX_UNSENT := 1 << 20
## The datagram size transports design for.
const DATAGRAM_BUDGET := Frames.DATAGRAM_BUDGET
## Bytes in a length field, as streams put in front of each frame.
const LENGTH_SIZE := Frames.LENGTH_SIZE

## Oldest first.
var _incoming: Array[Packet] = []
var _target := 0
var _mode := TRANSFER_MODE_RELIABLE
var _channel := 0
var _refusing := false


func _get_available_packet_count() -> int:
	return _incoming.size()


func _get_packet_script() -> PackedByteArray:
	return _incoming.pop_front().data


# Godot asks for a packet's sender and mode before reading it, so these look
# at the oldest one.
func _get_packet_peer() -> int:
	return _incoming[0].from if _incoming else 0


func _get_packet_mode() -> MultiplayerPeer.TransferMode:
	return _incoming[0].mode if _incoming else TRANSFER_MODE_RELIABLE


func _get_packet_channel() -> int:
	return 0


func _get_max_packet_size() -> int:
	return Frames.MAX_FRAME - Frames.HEADER_MAX


func _set_transfer_mode(mode: MultiplayerPeer.TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
	return _mode


## Channels aren't used; everything shares one.
func _set_transfer_channel(channel: int) -> void:
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _set_target_peer(peer: int) -> void:
	_target = peer


func _set_refuse_new_connections(enable: bool) -> void:
	_refusing = enable


func _is_refusing_new_connections() -> bool:
	return _refusing


func _is_server_relay_supported() -> bool:
	return false


## [param frame] with its length in front, as streams carry it.
static func _stream(frame: PackedByteArray) -> PackedByteArray:
	return Frames.prefixed(frame)


## The server's first frame to a connection: its peer ID.
static func _peer_id_frame(id: int) -> PackedByteArray:
	return Frames.make(Frames.Kind.PEER_ID, Frames.u32(id))


## Whether [param frame] is a whole peer-ID frame.
static func _is_peer_id_frame(frame: PackedByteArray) -> bool:
	return frame[0] == Frames.Kind.PEER_ID and frame.size() >= Frames.PEER_ID_SIZE


## The ID in a peer-ID frame; see [method _is_peer_id_frame].
static func _peer_id_of(frame: PackedByteArray) -> int:
	return frame.decode_u32(Frames.KIND_SIZE)


## The relay's (or direct client's) first frame to the game server: its
## vouched account ID.
static func _identity_frame(account_id: String) -> PackedByteArray:
	return Frames.make(Frames.Kind.IDENTITY, account_id.to_utf8_buffer())


## Whether [param frame] has the IDENTITY kind (regardless of payload size).
static func _is_identity_kind(frame: PackedByteArray) -> bool:
	return frame[0] == Frames.Kind.IDENTITY


## Whether [param frame] is a valid IDENTITY frame with a non-empty account ID.
static func _is_identity_frame(frame: PackedByteArray) -> bool:
	var body_size := frame.size() - Frames.KIND_SIZE
	return (_is_identity_kind(frame)
			and body_size >= 1 and body_size <= Frames.MAX_IDENTITY_BYTES)


## The account ID in an IDENTITY frame; see [method _is_identity_frame].
static func _identity_of(frame: PackedByteArray) -> String:
	return frame.slice(Frames.KIND_SIZE).get_string_from_utf8()


## Ordered packets are numbered so the receiver can drop ones that arrive
## after a newer one.
func _frame(link: Link, packet: PackedByteArray) -> PackedByteArray:
	match _mode:
		TRANSFER_MODE_RELIABLE:
			return Frames.make(Frames.Kind.RELIABLE, packet)
		TRANSFER_MODE_UNRELIABLE:
			return Frames.make(Frames.Kind.UNRELIABLE, packet)
	link.send_seq += 1
	var payload := Frames.u32(link.send_seq)
	payload.append_array(packet)
	return Frames.make(Frames.Kind.ORDERED, payload)


func _receive(frame: PackedByteArray, from: int, link: Link) -> void:
	var body := frame.slice(Frames.KIND_SIZE)
	match frame[0]:
		Frames.Kind.RELIABLE:
			_deliver(Packet.new(from, TRANSFER_MODE_RELIABLE, body))
		Frames.Kind.UNRELIABLE:
			_deliver(Packet.new(from, TRANSFER_MODE_UNRELIABLE, body))
		Frames.Kind.ORDERED:
			if frame.size() < Frames.ORDERED_HEADER:
				return
			if not link.receive_ordered(frame.decode_u32(Frames.KIND_SIZE)):
				return
			_deliver(Packet.new(from, TRANSFER_MODE_UNRELIABLE_ORDERED,
					frame.slice(Frames.ORDERED_HEADER)))


## Hands [param packet] to Godot.
func _deliver(packet: Packet) -> void:
	_incoming.append(packet)


## Call after [method StreamPeerTCP.poll]. Returns false once the connection
## should be dropped.
func _pump_tcp(tcp: StreamPeerTCP, link: Link, on_frame: Callable) -> bool:
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var available := tcp.get_available_bytes()
	if available > 0:
		# [error, bytes]
		var got: Array = tcp.get_partial_data(available)
		if got[0] != OK:
			return false
		link.reader.feed(got[1])
	var frame := link.reader.next()
	while not frame.is_empty():
		on_frame.call(frame)
		frame = link.reader.next()
	return not link.reader.failed and _flush_tcp(tcp, link)


## Partial writes, so a slow connection never stalls the game loop.
func _flush_tcp(tcp: StreamPeerTCP, link: Link) -> bool:
	if link.unsent.is_empty():
		return true
	# [error, bytes written]
	var sent: Array = tcp.put_partial_data(link.unsent)
	if sent[0] != OK:
		return false
	link.unsent = link.unsent.slice(sent[1])
	return link.unsent.size() <= MAX_UNSENT


## One connection's framing state.
class Link:
	var reader := Frames.Reader.new()
	var unsent := PackedByteArray()
	# Sequence numbers start at 1, so 0 means none yet.
	var send_seq := 0
	var recv_seq := 0
	# Ordered frames received on this link, for measuring loss.
	## Kept.
	var frames_received := 0
	## Skipped over by a newer one; a late one counts here too.
	var frames_missed := 0
	## Dropped for arriving after a newer one.
	var frames_late := 0

	## Counts the ordered frame numbered [param seq] and returns whether to
	## keep it: false when it or a newer one already arrived.
	func receive_ordered(seq: int) -> bool:
		if seq <= recv_seq:
			frames_late += 1
			return false
		if recv_seq > 0:
			frames_missed += seq - recv_seq - 1
		recv_seq = seq
		frames_received += 1
		return true


class Packet:
	var from: int
	var mode: MultiplayerPeer.TransferMode
	var data: PackedByteArray
	## When the packet arrived on the client, in local seconds; 0 on the server.
	var arrived_at := 0.0

	func _init(peer: int, transfer_mode: MultiplayerPeer.TransferMode,
			bytes: PackedByteArray) -> void:
		from = peer
		mode = transfer_mode
		data = bytes
