extends Node
## Bounded transport orchestration. No socket is constructed here.
## Explicit loopback/production wrappers supply their own backend. Offline tests
## inject a fake backend. Never starts from construction or tree entry.

signal finished(result: Dictionary)
signal song_installed(result: Dictionary)
signal session_started(result: Dictionary)
signal status_changed(state: Dictionary)

const Session = preload("res://switch_adapter/lan_import_session.gd")
const MAX_READS_PER_FRAME := 4
const MAX_WRITE_BYTES_PER_FRAME := 8192
const RESPONSE_TIMEOUT_MS := 5000
const INSTALL_TIMEOUT_MS := 60000

var _session: RefCounted
var _server: RefCounted
var _bind_address := ""
var _peer: RefCounted
var _request_id := 0
var _phase := "disabled"
var _worker: Thread
var _install_started_ms := 0
var _response := PackedByteArray()
var _response_offset := 0
var _response_deadline_ms := 0
var _pending_result: Dictionary = {}
var _terminal_response := false
var _interruption := ""
var _port := 0
var _expires_ms := 0
var _accepted_peers := 0
var _rejected_concurrent_peers := 0
var _generation := 0
var _finished_generation := -1
var _exiting := false
var _terminal_notice_pending := false

func _start_bound_session(server: RefCounted, address: String, port: int) -> Dictionary:
	if _exiting or not is_inside_tree():
		return {"ok": false, "code": "lifecycle", "error": "An exiting or detached import service cannot start."}
	if _phase != "disabled" or _worker != null or _terminal_notice_pending:
		return {"ok": false, "code": "busy", "error": "An import session is already active."}
	if server == null or not Session._valid_authority(address + ":" + str(port)):
		return {"ok": false, "code": "port", "error": "The explicit private IPv4 address or port is invalid."}
	# Keep cleanup-failure lockout across explicit restarts of this transport.
	if _session == null:
		_session = Session.new()
	var result: Dictionary = _session.start_explicit_session(address + ":" + str(port), Time.get_ticks_msec())
	if not result.ok:
		return result
	_generation += 1
	_server = server
	_bind_address = address
	_port = port
	_expires_ms = 0
	# The wrapper chooses the backend/address; the orchestrator also rejects
	# wildcard/public/noncanonical authorities before reaching this call.
	var error: int = _server.listen(port, address)
	if error != OK:
		_stop_listener()
		_session.cancel()
		_queue_notice("status", status())
		return {"ok": false, "code": "bind", "error": "The explicit local socket could not be bound.", "godot_error": error}
	_expires_ms = result.expires_ms
	_interruption = ""
	_accepted_peers = 0
	_rejected_concurrent_peers = 0
	_set_phase("waiting")
	result["listener_started"] = true
	result["bind_address"] = address
	result["port"] = port
	_queue_notice("started", result)
	return result

func status() -> Dictionary:
	return {"phase": _phase, "listener_started": _server != null and _server.is_listening(), "bind_address": _bind_address, "port": _port, "expires_ms": _expires_ms, "accepted_peers": _accepted_peers, "rejected_concurrent_peers": _rejected_concurrent_peers, "worker_active": _worker != null, "completion_pending": _terminal_notice_pending}

func _process(_delta: float) -> void:
	if _phase == "disabled":
		return
	var now := Time.get_ticks_msec()
	if _worker != null:
		# Session methods are single-owner; during the worker only cancellation
		# crosses threads. In particular do NOT call Session.tick/status/feed.
		if _peer != null:
			_peer.poll()
			if _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				_interruption = "disconnect"
				_session.request_cancel()
				_disconnect_peer()
			elif _peer.get_available_bytes() > 0:
				_interruption = "extra_bytes"
				_session.request_cancel()
				_disconnect_peer()
		if now - _install_started_ms >= INSTALL_TIMEOUT_MS:
			_interruption = "install_timeout"
			_session.request_cancel()
		if not _worker.is_alive():
			var result: Dictionary = _worker.wait_to_finish()
			_worker = null
			if not _interruption.is_empty():
				# Cancellation after the atomic commit cannot undo an installed
				# song. Preserve the true installer outcome instead of lying.
				result["transport_interruption"] = _interruption
			if result.ok and result.get("code") == "installed":
				_queue_notice("installed", result)
			_queue_response(result, true, now)
		return
	if _phase == "responding":
		_flush_response(now)
		return
	var timed: Dictionary = _session.tick(now)
	if not timed.ok:
		_queue_response(timed, true, now)
		return
	# Admit at most one connection per frame; excess accepted peers are closed.
	# During response flushing, OS backlog entries await the next admission poll.
	if _server.is_listening() and _server.is_connection_available():
		var incoming: RefCounted = _server.take_connection()
		if incoming != null:
			if _peer != null:
				_rejected_concurrent_peers += 1
				incoming.disconnect_from_host()
			else:
				var opened: Dictionary = _session.begin_request(now)
				if not opened.ok:
					incoming.disconnect_from_host()
					_queue_response(opened, true, now)
					return
				_peer = incoming
				_peer.set_no_delay(true)
				_request_id = opened.request_id
				_accepted_peers += 1
				_set_phase("receiving")
	if _peer == null:
		return
	_peer.poll()
	for _read_index in range(MAX_READS_PER_FRAME):
		var available: int = _peer.get_available_bytes()
		if available <= 0:
			break
		var read: Array = _peer.get_partial_data(mini(available, Session.Request.MAX_FEED_BYTES))
		if read[0] != OK or read[1].is_empty():
			if read[0] != OK:
				_queue_response(_session.finish_input(_request_id, now), true, now)
			return
		var result: Dictionary = _session.feed(_request_id, read[1], now)
		if not result.ok:
			_queue_response(result, true, now)
			return
		if result.event == "page_ready":
			_queue_response(result, false, now)
			return
		if result.event == "awaiting_install":
			_stop_listener()
			if _peer.get_available_bytes() > 0:
				_queue_response(_session.feed(_request_id, PackedByteArray([0]), now), true, now)
				return
			_worker = Thread.new()
			_install_started_ms = now
			_set_phase("installing")
			var error := _worker.start(_install_on_worker)
			if error != OK:
				_worker = null
				_session.cancel()
				_queue_response({"ok": false, "code": "worker", "error": "The bounded installer worker could not start."}, true, now)
			return
	if _peer != null and _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		_queue_response(_session.finish_input(_request_id, now), true, now)

func _install_on_worker() -> Dictionary:
	return _session.install_received(Time.get_ticks_msec())

func cancel_import() -> void:
	if _exiting or _phase == "disabled":
		return
	_stop_listener()
	_disconnect_peer()
	if _phase == "responding" and _terminal_response:
		# The transaction already ended. Do not replace a committed install
		# (or its true rejection) with a fictitious cancellation result.
		_pending_result["transport_interruption"] = "cancelled_after_result"
		_pending_result["response_delivery"] = "unconfirmed"
		_finish_response()
		return
	if _worker != null:
		_interruption = "cancelled"
		_session.request_cancel()
		_set_phase("cancelling")
		return
	if _session != null and _phase != "disabled":
		var result: Dictionary = _session.cancel()
		_queue_response(result, true, Time.get_ticks_msec())

func _queue_response(result: Dictionary, terminal: bool, now_ms: int) -> void:
	_pending_result = result.duplicate()
	_terminal_response = terminal
	if terminal:
		_stop_listener()
	_response = result.get("response", Session.make_response(400, "text/plain; charset=utf-8", "Import ended. Check the game for details.".to_utf8_buffer()))
	if _response.size() > MAX_WRITE_BYTES_PER_FRAME:
		_session.cancel()
		_pending_result = {"ok": false, "code": "response_limit", "error": "A bounded response exceeded its budget."}
		_terminal_response = true
		_stop_listener()
		_response.clear()
	_response_offset = 0
	_response_deadline_ms = now_ms + RESPONSE_TIMEOUT_MS
	_set_phase("responding")
	if _peer == null:
		_finish_response()

func _flush_response(now_ms: int) -> void:
	if _peer == null:
		_finish_response()
		return
	_peer.poll()
	if _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or now_ms >= _response_deadline_ms:
		_pending_result["response_delivery"] = "unconfirmed"
		_pending_result["transport_interruption"] = "response_timeout" if now_ms >= _response_deadline_ms else "response_disconnect"
		if not _terminal_response:
			_session.cancel()
			_terminal_response = true
			_pending_result = {"ok": false, "code": "response_timeout", "error": "The response peer disconnected or stopped reading."}
		_finish_response()
		return
	if _response_offset < _response.size():
		var sent: Array = _peer.put_partial_data(_response.slice(_response_offset, mini(_response_offset + MAX_WRITE_BYTES_PER_FRAME, _response.size())))
		if sent[0] != OK:
			_pending_result["response_delivery"] = "unconfirmed"
			_pending_result["transport_interruption"] = "response_write"
			if not _terminal_response:
				_session.cancel()
				_terminal_response = true
				_pending_result = {"ok": false, "code": "response_write", "error": "The HTTP response could not be written."}
			_finish_response()
			return
		_response_offset += sent[1]
	if _response_offset == _response.size():
		_finish_response()

func _finish_response() -> void:
	_disconnect_peer()
	_response.clear()
	_request_id = 0
	if _terminal_response:
		_stop_listener()
		if _finished_generation != _generation:
			_finished_generation = _generation
			_terminal_notice_pending = true
			_set_phase("disabled")
			_queue_notice("finished", _pending_result)
	else:
		_set_phase("waiting")

func _disconnect_peer() -> void:
	if _peer != null:
		_peer.disconnect_from_host()
	_peer = null

func _exit_tree() -> void:
	_exiting = true
	_stop_listener()
	_disconnect_peer()
	if _worker != null:
		_session.request_cancel()
		_worker.wait_to_finish()
		_worker = null
	elif _session != null:
		_session.cancel()
	# No callback during removal can reopen a detached service.
	_phase = "disabled"

func pause_import() -> void:
	cancel_import()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		cancel_import()

func _stop_listener() -> void:
	if _server != null:
		_server.stop()

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func cancel() -> void:
	cancel_import()

func shutdown() -> void:
	# Stop network immediately; worker cancellation completes cooperatively.
	# Keep the node alive until finished when possible, rather than blocking UI.
	cancel_import()

func _set_phase(value: String) -> void:
	if _phase == value:
		return
	_phase = value
	_queue_notice("status", status())

func _queue_notice(kind: String, payload: Dictionary) -> void:
	call_deferred("_deliver_notice", kind, payload.duplicate(true), _generation)

func _deliver_notice(kind: String, payload: Dictionary, generation: int) -> void:
	if _exiting or generation != _generation:
		return
	match kind:
		"status":
			status_changed.emit(payload)
		"started":
			if _server != null and _server.is_listening():
				session_started.emit(payload)
		"installed":
			song_installed.emit(payload)
		"finished":
			# A disabled-status callback cannot reopen ahead of this result.
			# Clear before emit so an explicit restart from finished is safe.
			_terminal_notice_pending = false
			finished.emit(payload)
