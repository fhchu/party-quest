extends RefCounted
## Fetches GET /api/me on the relay with credentials so the browser keeps its
## first-party HttpOnly account cookie and gets a short-lived connect ticket
## for WebTransport.

const ME_PATH := "/api/me"

const JS := """
window.pqAuth = window.pqAuth || (() => {
	const reqs = new Map();
	let nextId = 1;
	return {
		start(url) {
			const id = nextId++;
			const state = { settled: false, ok: false, status: 0, ticket: '' };
			reqs.set(id, state);
			fetch(url, { credentials: 'include' }).then(async (resp) => {
				state.status = resp.status;
				if (resp.ok) {
					const body = await resp.json();
					if (body && typeof body.ticket === 'string' && body.ticket !== '') {
						state.ok = true;
						state.ticket = body.ticket;
					}
				}
				state.settled = true;
			}).catch(() => {
				state.settled = true;
			});
			return id;
		},
		poll(id) {
			const state = reqs.get(id);
			if (!state || !state.settled) return '';
			reqs.delete(id);
			return JSON.stringify({
				ok: state.ok,
				status: state.status,
				ticket: state.ticket,
			});
		},
		cancel(id) {
			reqs.delete(id);
		},
	};
})();
"""

var _js: JavaScriptObject
var _request_id := 0


func is_pending() -> bool:
	return _request_id != 0


func start(url: String) -> void:
	cancel()
	JavaScriptBridge.eval(JS, true)
	_js = JavaScriptBridge.get_interface("pqAuth")
	_request_id = int(_js.start(url))


func cancel() -> void:
	if _js and _request_id != 0:
		_js.cancel(_request_id)
	_request_id = 0


## Null while the request is still in flight.
func poll() -> Reply:
	if _request_id == 0:
		return null
	var raw := str(_js.poll(_request_id))
	if raw.is_empty():
		return null
	_request_id = 0
	var parsed: Variant = JSON.parse_string(raw)
	var reply := Reply.new()
	if parsed is Dictionary:
		reply.ok = bool(parsed.get("ok", false))
		reply.status = int(parsed.get("status", 0))
		reply.ticket = str(parsed.get("ticket", ""))
	return reply


class Reply:
	var ok := false
	var status := 0
	var ticket := ""
