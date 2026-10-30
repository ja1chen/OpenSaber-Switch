extends RefCounted
## OFFLINE CORE ONLY. This class never binds, listens, connects, discovers peers,
## or invokes the old SongUploader. A future separately approved transport owns
## socket lifecycle and must obey the integration contract in README.md.
## Single owner thread for all methods except request_cancel(). The owner may
## run install_received() on its worker while UI calls only request_cancel().

const Request = preload("res://switch_adapter/bounded_upload_request.gd")
const Installer = preload("res://switch_adapter/safe_song_install.gd")
const SESSION_TTL_MS := 120000
const MAX_REQUESTS := 16
const MAX_CONCURRENT_REQUESTS := 1

var _enabled := false
var _phase := "disabled"
var _host := ""
var _route := ""
var _expires_ms := 0
var _last_clock_ms := 0
var _request_count := 0
var _next_id := 1
var _active_id := 0
var _request: RefCounted
var _installer := Installer.new()
var _cancel_lock := Mutex.new()
var _cancel_requested := false
var _cleanup_blocked := false

func status() -> Dictionary:
	return {"enabled": _enabled, "phase": _phase, "active_requests": 1 if _active_id != 0 else 0, "request_count": _request_count, "expires_ms": _expires_ms}

func start_explicit_session(authority: String, now_ms: int) -> Dictionary:
	if _phase not in ["disabled", "finished", "cancelled", "expired"] or _cleanup_blocked:
		return _error("busy", "An import is still active or needs temporary-storage cleanup.")
	if now_ms < 0 or not _valid_authority(authority):
		return _error("authority", "Select one canonical private IPv4 or loopback address and a port from 1024 to 65535.")
	var nonce := Crypto.new().generate_random_bytes(24).hex_encode()
	if nonce.length() != 48:
		return _error("random", "A cryptographic one-session token could not be created.")
	_cancel_lock.lock()
	_cancel_requested = false
	_cancel_lock.unlock()
	# A new installer clears any previous unconsumed cancellation flag.
	_installer = Installer.new()
	_enabled = true
	_phase = "waiting"
	_host = authority
	_route = "/import/" + nonce
	_expires_ms = now_ms + SESSION_TTL_MS
	_last_clock_ms = now_ms
	_request_count = 0
	return {"ok": true, "event": "session_created", "url": "http://" + _host + _route, "route": _route, "expires_ms": _expires_ms, "listener_started": false}

func begin_request(now_ms: int) -> Dictionary:
	var timed := tick(now_ms)
	if not timed.ok:
		return timed
	if not _enabled:
		return _error("disabled", "LAN import is not explicitly enabled.")
	if _active_id != 0:
		return _error("concurrency", "Only one bounded request may be active.")
	if _request_count >= MAX_REQUESTS:
		return _terminal_error("expired", "request_budget", "This session exhausted its request budget. Re-enable import explicitly.")
	_request_count += 1
	_active_id = _next_id
	_next_id += 1
	_request = Request.new(_host, _route, now_ms, _expires_ms)
	_phase = "receiving"
	return {"ok": true, "request_id": _active_id}

func feed(request_id: int, bytes: PackedByteArray, now_ms: int) -> Dictionary:
	var timed := tick(now_ms)
	if not timed.ok:
		return timed
	if request_id == _active_id and _phase == "awaiting_install" and not bytes.is_empty():
		return _terminal_error("finished", "extra_bytes", "Pipelining or bytes after the completed upload are not accepted.")
	if request_id != _active_id or _request == null or _phase != "receiving":
		return _error("request_id", "The request is not active. Close this connection.")
	return _handle_result(_request.feed(bytes, now_ms))

func finish_input(request_id: int, now_ms: int) -> Dictionary:
	var timed := tick(now_ms)
	if not timed.ok:
		return timed
	if request_id != _active_id or _request == null or _phase != "receiving":
		return _error("request_id", "The request is not active.")
	return _handle_result(_request.finish_input(now_ms))

func tick(now_ms: int) -> Dictionary:
	if _was_cancelled():
		return cancel()
	if _phase in ["disabled", "finished", "cancelled", "expired"]:
		return {"ok": true, "event": "inactive", "phase": _phase}
	if now_ms < _last_clock_ms:
		return _terminal_error("expired", "clock", "The session clock moved backwards.")
	_last_clock_ms = now_ms
	if now_ms >= _expires_ms:
		return _terminal_error("expired", "session_expired", "The short-lived import session expired.")
	if _phase == "receiving":
		var result: Dictionary = _request.tick(now_ms)
		if not result.ok:
			return _handle_result(result)
	return {"ok": true, "event": "active", "phase": _phase}

func _handle_result(result: Dictionary) -> Dictionary:
	if not result.ok:
		# Fail closed on the first malformed request. The user, not a remote peer,
		# must explicitly create another nonce/session after errors.
		var response := make_response(400, "text/plain; charset=utf-8", "Import rejected. Re-enable import in the game to try again.".to_utf8_buffer())
		_cleanup_blocked = result.has("cleanup_warning")
		_close("finished")
		result["close_connection"] = true
		result["close_listener"] = true
		result["response"] = response
		if _cleanup_blocked:
			result["cleanup_warning"] = "A private temporary upload remains and must be checked before re-enabling import."
		return result
	if result.event == "page_ready":
		_request.cleanup()
		_request = null
		_active_id = 0
		_phase = "waiting"
		return {"ok": true, "event": "page_ready", "close_connection": true, "response": make_response(200, "text/html; charset=utf-8", _form_html().to_utf8_buffer())}
	if result.event == "upload_ready":
		_enabled = false
		_phase = "awaiting_install"
		# Keep only this request/file until the explicit local install step runs.
		return {"ok": true, "event": "awaiting_install", "zip_bytes": result.zip_bytes, "close_listener": true, "close_connection": false}
	return result

func install_received(now_ms: int, cancel_check: Callable = Callable()) -> Dictionary:
	var timed := tick(now_ms)
	if not timed.ok:
		return timed
	if _phase != "awaiting_install" or _request == null:
		return _error("not_ready", "No complete upload is waiting for installation.")
	_phase = "installing"
	var result: Dictionary = _installer.install_zip(_request.ready_zip_path(), Installer.SONGS_DIRECTORY, func() -> bool: return _was_cancelled() or (cancel_check.is_valid() and bool(cancel_check.call())))
	_cleanup_blocked = not _request.cleanup() or result.has("cleanup_warning")
	_request = null
	_active_id = 0
	_enabled = false
	_phase = "finished"
	_route = ""
	if _cleanup_blocked and not result.has("cleanup_warning"):
		result["cleanup_warning"] = "The temporary upload could not be removed; check private storage before another import."
	result["close_connection"] = true
	result["close_listener"] = true
	var message := "Song installed. Return to the game. Re-enable import there to send another song." if result.ok else "Song was not installed. See the game for details and explicitly re-enable import to try again."
	result["response"] = make_response(200 if result.ok else 400, "text/plain; charset=utf-8", message.to_utf8_buffer())
	return result

func request_cancel() -> void:
	# The only method safe to call concurrently while the owner installs.
	_cancel_lock.lock()
	_cancel_requested = true
	_cancel_lock.unlock()
	_installer.request_cancel()

func cancel() -> Dictionary:
	request_cancel()
	if _phase == "installing":
		return {"ok": true, "event": "cancellation_requested", "close_listener": true}
	_close("cancelled")
	var result := _error("cancelled", "The import session was cancelled.")
	result["close_listener"] = true
	result["close_connection"] = true
	if _cleanup_blocked:
		result["cleanup_warning"] = "A private temporary upload remains and must be checked before re-enabling import."
	return result

func _was_cancelled() -> bool:
	_cancel_lock.lock()
	var cancelled := _cancel_requested
	_cancel_lock.unlock()
	return cancelled

func _close(next_phase: String) -> void:
	if _request != null:
		_cleanup_blocked = not _request.cleanup() or _cleanup_blocked
	_request = null
	_active_id = 0
	_enabled = false
	_phase = next_phase
	_route = ""

func _terminal_error(next_phase: String, reason: String, message: String) -> Dictionary:
	_close(next_phase)
	var result := _error(reason, message)
	result["close_connection"] = true
	result["close_listener"] = true
	if _cleanup_blocked:
		result["cleanup_warning"] = "A private temporary upload remains and must be checked before re-enabling import."
	return result

func _form_html() -> String:
	# The only interpolated value is our own fixed-prefix hex nonce route.
	return '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OpenSaber song import</title><body><h1>Import one song ZIP</h1><p>This local session expires after two minutes. Maximum ZIP size: 64 MiB. Only supported v2 metadata and v2/v3 beatmaps are accepted; scripts and required mods are rejected.</p><form method="post" action="%s" enctype="multipart/form-data"><label>Song ZIP <input type="file" name="file" accept=".zip,application/zip" required></label><button type="submit">Import song</button></form><p>Cancel or close import from the game. Use only a trusted private Wi-Fi network: this local HTTP page is not encrypted.</p></body></html>' % _route

static func make_response(status_code: int, content_type: String, body: PackedByteArray) -> PackedByteArray:
	var reason := "OK" if status_code == 200 else "Bad Request"
	var headers := "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'\r\n\r\n" % [status_code, reason, content_type, body.size()]
	return headers.to_ascii_buffer() + body

static func _error(code: String, message: String) -> Dictionary:
	return {"ok": false, "code": code, "error": message}

static func _valid_authority(authority: String) -> bool:
	var parts := authority.split(":", true)
	if parts.size() != 2 or not Request._digits(parts[1]) or str(parts[1].to_int()) != parts[1]:
		return false
	var port := parts[1].to_int()
	if port < 1024 or port > 65535:
		return false
	var octets := parts[0].split(".", true)
	if octets.size() != 4:
		return false
	var values: Array[int] = []
	for octet: String in octets:
		if octet.length() > 3 or not Request._digits(octet) or str(octet.to_int()) != octet or octet.to_int() > 255:
			return false
		values.append(octet.to_int())
	return values[0] == 10 or (values[0] == 172 and values[1] >= 16 and values[1] <= 31) or (values[0] == 192 and values[1] == 168) or parts[0] == "127.0.0.1"
