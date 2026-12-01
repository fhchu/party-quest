extends GdUnitTestSuite

const Frames := preload("res://net/frames.gd")
const FramedPeer := preload("res://net/framed_peer.gd")


func test_reader_splits_a_stream_into_frames() -> void:
	var a := Frames.make(Frames.Kind.RELIABLE, PackedByteArray([1, 2, 3]))
	var b := Frames.make(Frames.Kind.UNRELIABLE, PackedByteArray([4]))
	var stream := Frames.prefixed(a) + Frames.prefixed(b)
	assert_array(_read_a_byte_at_a_time(stream)).is_equal([a, b])


## The frames a reader finds in [param stream] fed one byte at a time, as a
## slow connection might deliver it.
func _read_a_byte_at_a_time(stream: PackedByteArray) -> Array[PackedByteArray]:
	var reader := Frames.Reader.new()
	var out: Array[PackedByteArray] = []
	for byte in stream:
		reader.feed(PackedByteArray([byte]))
		var frame := reader.next()
		if not frame.is_empty():
			out.append(frame)
	return out


func test_reader_fails_on_an_oversized_length() -> void:
	var reader := Frames.Reader.new()
	reader.feed(Frames.u32(Frames.MAX_FRAME + 1))
	assert_array(reader.next()).is_empty()
	assert_bool(reader.failed).is_true()


func test_ordered_packets_that_arrive_late_are_dropped() -> void:
	var sender: FramedPeer = auto_free(FramedPeer.new())
	var receiver: FramedPeer = auto_free(FramedPeer.new())
	var out_link := FramedPeer.Link.new()
	var in_link := FramedPeer.Link.new()
	sender._set_transfer_mode(MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)
	var first := sender._frame(out_link, PackedByteArray([1]))
	var second := sender._frame(out_link, PackedByteArray([2]))
	var from := 7
	receiver._receive(second, from, in_link)
	receiver._receive(first, from, in_link)
	assert_int(receiver._get_available_packet_count()).is_equal(1)
	assert_int(receiver._get_packet_peer()).is_equal(from)
	assert_int(receiver._get_packet_mode()).is_equal(
			MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED)
	assert_array(receiver._get_packet_script()).is_equal(PackedByteArray([2]))


func test_reliable_and_unreliable_packets_all_arrive() -> void:
	var sender: FramedPeer = auto_free(FramedPeer.new())
	var receiver: FramedPeer = auto_free(FramedPeer.new())
	var link := FramedPeer.Link.new()
	_send(sender, receiver, link, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	_send(sender, receiver, link, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE)
	assert_int(receiver._get_available_packet_count()).is_equal(2)
	assert_int(receiver._get_packet_mode()).is_equal(MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	assert_array(receiver._get_packet_script()).is_equal(
			PackedByteArray([MultiplayerPeer.TRANSFER_MODE_RELIABLE]))
	assert_int(receiver._get_available_packet_count()).is_equal(1)
	assert_int(receiver._get_packet_mode()).is_equal(MultiplayerPeer.TRANSFER_MODE_UNRELIABLE)
	assert_array(receiver._get_packet_script()).is_equal(
			PackedByteArray([MultiplayerPeer.TRANSFER_MODE_UNRELIABLE]))
	assert_int(receiver._get_available_packet_count()).is_equal(0)


func test_reader_handles_a_burst_of_frames_in_one_feed() -> void:
	var a := Frames.make(Frames.Kind.RELIABLE, PackedByteArray([1, 2]))
	var b := Frames.make(Frames.Kind.UNRELIABLE, PackedByteArray([3, 4, 5]))
	var c := Frames.make(Frames.Kind.RELIABLE, PackedByteArray([6]))
	var reader := Frames.Reader.new()
	reader.feed(Frames.prefixed(a) + Frames.prefixed(b) + Frames.prefixed(c))
	assert_array(reader.next()).is_equal(a)
	assert_array(reader.next()).is_equal(b)
	assert_array(reader.next()).is_equal(c)
	assert_array(reader.next()).is_empty()


## Frames a one-byte packet in [param mode] from [param sender] and hands it
## to [param receiver].
func _send(sender: FramedPeer, receiver: FramedPeer, link: FramedPeer.Link,
		mode: MultiplayerPeer.TransferMode) -> void:
	sender._set_transfer_mode(mode)
	receiver._receive(sender._frame(link, PackedByteArray([mode])), 1, link)
