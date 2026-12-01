extends "res://client/client_peer.gd"
## Reliable frames share one stream; the rest go as datagrams, so a lost one
## never holds up the others. Godot has no WebTransport API, hence [constant JS].

## Inbox chunk types.
enum Chunk {
	STREAM,
	DATAGRAM,
	CLOSED,
}

## GDScript can only poll JavaScript, so received data waits in an inbox and
## is read as one buffer per frame: chunks of type u8 ([enum Chunk]), age f64
## (seconds since arrival, little-endian), length u32 (little-endian), bytes.
## Closing is the last chunk, so the peer's status is the only connection
## state. Names in braces are filled in from the GDScript constants, so each
## number is written once.
const JS := """
window.pqTransport = window.pqTransport || (() => {
	const STREAM = {STREAM}, DATAGRAM = {DATAGRAM}, CLOSED = {CLOSED};
	const CHUNK_AGE_AT = {CHUNK_AGE_AT}, CHUNK_LENGTH_AT = {CHUNK_LENGTH_AT},
		CHUNK_HEADER = {CHUNK_HEADER};
	const conns = new Map();
	let nextId = 1;
	const fromBase64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
	const empty = new Uint8Array(0);

	function closed(c) {
		if (c.closed) return;
		c.closed = true;
		c.inbox.push([CLOSED, performance.now(), empty]);
	}

	async function read(c, readable, type) {
		const reader = readable.getReader();
		try {
			for (;;) {
				const { value, done } = await reader.read();
				if (done) break;
				c.inbox.push([type, performance.now(), value]);
			}
		} catch (e) {}
		if (type !== STREAM) return;
		closed(c);
		// The relay ends the stream when the game server closes, then waits
		// for this close, so frames it sent last (a reject) aren't dropped
		// (finish in relay/relay.go).
		try { c.wt.close(); } catch (e) {}
	}

	// Closing a tab may not end its session (iOS Safari can keep the
	// connection alive), so the server would keep its seat as connected.
	// pagehide fires on close, where unload often doesn't. Not close(id):
	// each entry stays so its inbox still delivers CLOSED, and a page
	// restored from the back/forward cache reconnects.
	window.addEventListener('pagehide', () => {
		for (const c of conns.values()) {
			if (c.wt) {
				try { c.wt.close(); } catch (e) {}
			}
		}
	});

	return {
		open(url, certHashUrl, fallbackDatagram) {
			const id = nextId++;
			const c = { closed: false, inbox: [], wt: null, stream: null,
				datagrams: null, maxDatagram: fallbackDatagram };
			conns.set(id, c);
			(async () => {
				try {
					const options = {};
					if (certHashUrl) {
						// A self-signed certificate is trusted only by its hash.
						const hash = (await (await fetch(certHashUrl)).text()).trim();
						options.serverCertificateHashes = [
							{ algorithm: 'sha-256', value: fromBase64(hash) }];
					}
					c.wt = new WebTransport(url, options);
					c.wt.closed.finally(() => closed(c));
					await c.wt.ready;
					// The relay opens the stream: one opened here wouldn't reach the
					// relay until written to, and nothing is written before the peer ID.
					const incoming = c.wt.incomingBidirectionalStreams.getReader();
					const { value: bidi } = await incoming.read();
					incoming.releaseLock();
					c.stream = bidi.writable.getWriter();
					// Safari has only createWritable; Chrome may lack it.
					const d = c.wt.datagrams;
					c.datagrams = (d.createWritable ? d.createWritable() : d.writable).getWriter();
					c.maxDatagram = c.wt.datagrams.maxDatagramSize || fallbackDatagram;
					read(c, bidi.readable, STREAM);
					read(c, c.wt.datagrams.readable, DATAGRAM);
				} catch (e) {
					console.warn('game connection failed:', e);
					closed(c);
				}
			})();
			return id;
		},

		drain(id) {
			const c = conns.get(id);
			if (!c || c.inbox.length === 0) return null;
			const drainedAt = performance.now();
			let size = 0;
			for (const [, , bytes] of c.inbox) size += CHUNK_HEADER + bytes.length;
			const out = new Uint8Array(size);
			const view = new DataView(out.buffer);
			let at = 0;
			for (const [type, arrivedAt, bytes] of c.inbox) {
				out[at] = type;
				view.setFloat64(at + CHUNK_AGE_AT, Math.max(0, (drainedAt - arrivedAt) / 1000), true);
				view.setUint32(at + CHUNK_LENGTH_AT, bytes.length, true);
				out.set(bytes, at + CHUNK_HEADER);
				at += CHUNK_HEADER + bytes.length;
			}
			c.inbox = [];
			return out.buffer;
		},

		sendStream(id, base64) {
			const c = conns.get(id);
			if (c && c.stream) c.stream.write(fromBase64(base64)).catch(() => {});
		},

		// Frames are kept under the datagram budget (frames.gd), so a bigger
		// one is a bug.
		sendDatagram(id, base64) {
			const c = conns.get(id);
			if (!c || !c.datagrams) return;
			const bytes = fromBase64(base64);
			if (bytes.length > c.maxDatagram) {
				console.error(`dropped a ${bytes.length}-byte frame: ` +
					`datagrams hold at most ${c.maxDatagram} bytes`);
				return;
			}
			c.datagrams.write(bytes).catch(() => {});
		},

		close(id) {
			const c = conns.get(id);
			conns.delete(id);
			if (c && c.wt) {
				try { c.wt.close(); } catch (e) {}
			}
		},
	};
})();
"""

const CHUNK_AGE_AT := 1
const AGE_SIZE := 8
const CHUNK_LENGTH_AT := CHUNK_AGE_AT + AGE_SIZE
const CHUNK_HEADER := CHUNK_LENGTH_AT + LENGTH_SIZE

var _js: JavaScriptObject
var _handle := 0
var _drain_expr := ""


## Whether this browser has WebTransport. Always false off the web.
static func is_supported() -> bool:
	# eval hands a JavaScript boolean back as an int.
	return (OS.has_feature("web")
			and bool(JavaScriptBridge.eval("typeof WebTransport !== 'undefined'", true)))


func _poll_transport() -> void:
	# An ArrayBuffer comes back from eval as a PackedByteArray.
	var inbox: Variant = JavaScriptBridge.eval(_drain_expr, true)
	if inbox is PackedByteArray:
		_read_inbox(inbox, _now())


func _send_frame(frame: PackedByteArray, frame_mode: TransferMode) -> void:
	if frame_mode == TRANSFER_MODE_RELIABLE:
		_js.sendStream(_handle, Marshalls.raw_to_base64(_stream(frame)))
	else:
		_js.sendDatagram(_handle, Marshalls.raw_to_base64(frame))


func _close_transport() -> void:
	if _js:
		_js.close(_handle)


## [param cert_hash_url]: where to fetch a self-signed relay certificate's
## hash; empty for a real certificate.
func connect_to(url: String, cert_hash_url: String) -> Error:
	if not OS.has_feature("web"):
		return ERR_UNAVAILABLE
	JavaScriptBridge.eval(JS.format({
		"STREAM": Chunk.STREAM, "DATAGRAM": Chunk.DATAGRAM, "CLOSED": Chunk.CLOSED,
		"CHUNK_AGE_AT": CHUNK_AGE_AT, "CHUNK_LENGTH_AT": CHUNK_LENGTH_AT,
		"CHUNK_HEADER": CHUNK_HEADER,
	}), true)
	_js = JavaScriptBridge.get_interface("pqTransport")
	_handle = int(_js.open(url, cert_hash_url, DATAGRAM_BUDGET))
	_drain_expr = "pqTransport.drain(%d)" % _handle
	return OK


func _read_inbox(inbox: PackedByteArray, drained_at: float) -> void:
	var at := 0
	while at + CHUNK_HEADER <= inbox.size():
		var age := inbox.decode_double(at + CHUNK_AGE_AT)
		var size := inbox.decode_u32(at + CHUNK_LENGTH_AT)
		var bytes := inbox.slice(at + CHUNK_HEADER, at + CHUNK_HEADER + size)
		_frame_at = drained_at - age
		match inbox[at]:
			Chunk.STREAM:
				_link.reader.feed(bytes)
				var frame := _link.reader.next()
				while not frame.is_empty():
					_on_frame(frame)
					frame = _link.reader.next()
				if _link.reader.failed:
					_frame_at = 0.0
					_lost()
					return
			Chunk.DATAGRAM:
				if not bytes.is_empty():
					_on_frame(bytes)
			Chunk.CLOSED:
				_frame_at = 0.0
				_lost()
				return
		at += CHUNK_HEADER + size
	_frame_at = 0.0
