extends RefCounted
## Transport-free, one-request HTTP/1.1 + single-file multipart parser.
## No sockets, DNS, threads, background work, or execution of uploaded content.
## All calls except file writes are bounded by MAX_FEED_BYTES and small headers.
## The caller MUST tick regularly, close the transport on any terminal result,
## and never reuse a connection. Every supplied timestamp is monotonic milliseconds.

const MAX_FEED_BYTES := 16384
const MAX_HEADER_BYTES := 8192
const MAX_PART_HEADER_BYTES := 4096
const MAX_HEADER_LINES := 40
const MAX_LINE_BYTES := 2048
const MAX_ZIP_BYTES := 64 * 1024 * 1024
const MAX_BODY_BYTES := MAX_ZIP_BYTES + MAX_PART_HEADER_BYTES + 256
const HEADER_TIMEOUT_MS := 5000
const IDLE_TIMEOUT_MS := 5000
const REQUEST_TIMEOUT_MS := 90000
const TEMP_ROOT := "user://OpenSaber/LanImport"

var state := "headers"
var code := ""
var zip_bytes := 0
var peak_buffer_bytes := 0
var file_write_calls := 0
var _expected_host := ""
var _expected_origin := ""
var _expected_path := ""
var _started_ms := 0
var _last_byte_ms := 0
var _last_clock_ms := 0
var _session_deadline_ms := 0
var _buffer := PackedByteArray()
var _body_received := 0
var _content_length := 0
var _multipart_state := "start"
var _boundary := PackedByteArray()
var _marker := PackedByteArray()
var _temp_path := ""
var _file: FileAccess
var _result: Dictionary = {}

func _init(host: String, route: String, now_ms: int, session_deadline_ms: int) -> void:
	_expected_host = host
	_expected_origin = "http://" + host
	_expected_path = route
	_started_ms = now_ms
	_last_byte_ms = now_ms
	_last_clock_ms = now_ms
	_session_deadline_ms = session_deadline_ms

func snapshot() -> Dictionary:
	if not _result.is_empty():
		return _result.duplicate()
	return {"ok": true, "event": "receiving", "state": state, "zip_bytes": zip_bytes}

func tick(now_ms: int) -> Dictionary:
	if _terminal():
		return snapshot()
	if now_ms < _last_clock_ms:
		return _fail("clock", "The request clock moved backwards.")
	_last_clock_ms = now_ms
	if now_ms >= _session_deadline_ms:
		return _fail("session_expired", "The import session expired.")
	if now_ms - _started_ms >= REQUEST_TIMEOUT_MS:
		return _fail("request_timeout", "The request exceeded its absolute time limit.")
	if state == "headers" and now_ms - _started_ms >= HEADER_TIMEOUT_MS:
		return _fail("header_timeout", "The request headers arrived too slowly.")
	if now_ms - _last_byte_ms >= IDLE_TIMEOUT_MS:
		return _fail("idle_timeout", "The upload stopped making progress.")
	return snapshot()

func feed(bytes: PackedByteArray, now_ms: int) -> Dictionary:
	if _terminal():
		if not bytes.is_empty() and state != "failed":
			return _fail("extra_bytes", "Pipelining and bytes after a request are not accepted.")
		return snapshot()
	var timed := tick(now_ms)
	if not timed.ok:
		return timed
	if bytes.size() > MAX_FEED_BYTES:
		return _fail("feed_limit", "The transport exceeded the bounded read size.")
	if bytes.is_empty():
		return snapshot()
	_last_byte_ms = now_ms
	if state == "headers":
		_buffer.append_array(bytes)
		_record_peak()
		var end := _find(_buffer, PackedByteArray([13, 10, 13, 10]))
		if end < 0:
			if _buffer.size() > MAX_HEADER_BYTES:
				return _fail("header_size", "The HTTP headers are too large.")
			return snapshot()
		if end + 4 > MAX_HEADER_BYTES:
			return _fail("header_size", "The HTTP headers are too large.")
		var raw_headers := _buffer.slice(0, end)
		var remainder := _buffer.slice(end + 4)
		_buffer.clear()
		if not _parse_headers(raw_headers):
			return snapshot()
		if state == "page_ready":
			if not remainder.is_empty():
				return _fail("extra_bytes", "GET bodies and pipelining are not accepted.")
			return snapshot()
		return _feed_body(remainder)
	return _feed_body(bytes)

func finish_input(now_ms: int) -> Dictionary:
	var timed := tick(now_ms)
	if not timed.ok or _terminal():
		return timed
	return _fail("truncated", "The connection ended before the request was complete.")

func cancel() -> Dictionary:
	return _fail("cancelled", "The import was cancelled.")

func ready_zip_path() -> String:
	return _temp_path if state == "upload_ready" else ""

func cleanup() -> bool:
	if _file != null:
		_file.close()
		_file = null
	if _temp_path.is_empty():
		return true
	var absolute := ProjectSettings.globalize_path(_temp_path)
	# Never traverse a directory symlink during cleanup, even on error.
	if _has_link_ancestor(absolute.get_base_dir()):
		return false
	if not FileAccess.file_exists(absolute) and not _is_link(absolute):
		_temp_path = ""
		return true
	if DirAccess.remove_absolute(absolute) != OK:
		return false
	_temp_path = ""
	return true

func _terminal() -> bool:
	return state in ["failed", "page_ready", "upload_ready"]

func _fail(reason: String, message: String) -> Dictionary:
	state = "failed"
	code = reason
	_buffer.clear()
	_result = {"ok": false, "event": "rejected", "code": reason, "error": message}
	if not cleanup():
		_result["cleanup_warning"] = "A private temporary upload could not be removed. Do not start another import until storage is checked."
	return snapshot()

func _parse_headers(raw: PackedByteArray) -> bool:
	for byte in raw:
		if byte not in [13, 10, 9] and (byte < 32 or byte > 126):
			_fail("header_syntax", "HTTP headers must use visible ASCII.")
			return false
	var lines := raw.get_string_from_ascii().split("\r\n", true)
	if lines.size() < 2 or lines.size() > MAX_HEADER_LINES:
		_fail("header_count", "The HTTP header count is invalid.")
		return false
	var request := lines[0].split(" ", true)
	if request.size() != 3 or request[2] != "HTTP/1.1" or lines[0].length() > MAX_LINE_BYTES:
		_fail("request_line", "A canonical HTTP/1.1 request line is required.")
		return false
	if request[0] not in ["GET", "POST"]:
		_fail("method", "Only GET and POST are accepted.")
		return false
	if request[1] != _expected_path:
		_fail("route", "The path or session token is not valid.")
		return false
	var headers: Dictionary = {}
	for index in range(1, lines.size()):
		var line: String = lines[index]
		if line.length() > MAX_LINE_BYTES or line.is_empty() or line.begins_with(" ") or line.begins_with("\t") or line.contains("\r") or line.contains("\n"):
			_fail("header_syntax", "Folded, oversized or malformed headers are not accepted.")
			return false
		var colon := line.find(":")
		if colon < 1 or not _token(line.substr(0, colon)):
			_fail("header_syntax", "The HTTP header name is invalid.")
			return false
		var key := line.substr(0, colon).to_lower()
		if headers.has(key):
			_fail("duplicate_header", "Duplicate HTTP headers are not accepted.")
			return false
		headers[key] = line.substr(colon + 1).strip_edges()
	for forbidden: String in ["transfer-encoding", "content-encoding", "expect", "trailer", "upgrade", "proxy-authorization", "forwarded", "x-forwarded-host", "x-http-method-override"]:
		if headers.has(forbidden):
			_fail("unsupported_header", "This HTTP transfer mode or proxy override is not supported.")
			return false
	if headers.get("host", "") != _expected_host:
		_fail("host", "The Host header does not match the explicitly selected LAN address.")
		return false
	if headers.has("origin") and headers.origin != _expected_origin:
		_fail("origin", "Cross-origin requests are not accepted.")
		return false
	if headers.has("sec-fetch-site") and headers["sec-fetch-site"] not in ["none", "same-origin"]:
		_fail("origin", "Cross-site requests are not accepted.")
		return false
	if request[0] == "POST" and headers.get("origin", "") != _expected_origin:
		_fail("origin", "Uploads require the same-origin browser form.")
		return false
	if headers.has("content-length"):
		var length_text: String = headers["content-length"]
		if length_text.is_empty() or length_text.length() > 9 or not _digits(length_text) or (length_text.length() > 1 and length_text.begins_with("0")):
			_fail("content_length", "Content-Length must be one canonical non-negative decimal integer.")
			return false
		_content_length = length_text.to_int()
	if request[0] == "GET":
		if _content_length != 0 or headers.has("content-type"):
			_fail("get_body", "GET requests must not have a body.")
			return false
		state = "page_ready"
		_result = {"ok": true, "event": "page_ready"}
		return true
	if not headers.has("content-length") or _content_length <= 0:
		_fail("content_length", "A positive Content-Length is required for uploads.")
		return false
	if _content_length > MAX_BODY_BYTES:
		_fail("body_limit", "The multipart upload exceeds the bounded archive size.")
		return false
	var content_type: String = headers.get("content-type", "")
	var expression := RegEx.new()
	expression.compile('^multipart/form-data;[ ]*boundary=(?:"([A-Za-z0-9_-]{1,70})"|([A-Za-z0-9_-]{1,70}))$')
	var matched := expression.search(content_type)
	if matched == null:
		_fail("content_type", "A supported multipart/form-data boundary is required.")
		return false
	var boundary_text := matched.get_string(1) if not matched.get_string(1).is_empty() else matched.get_string(2)
	_boundary = boundary_text.to_ascii_buffer()
	_marker = ("\r\n--" + boundary_text).to_ascii_buffer()
	state = "body"
	return true

func _feed_body(bytes: PackedByteArray) -> Dictionary:
	if _body_received + bytes.size() > _content_length:
		return _fail("length_conflict", "Bytes exceed Content-Length; pipelining is not accepted.")
	_body_received += bytes.size()
	_buffer.append_array(bytes)
	_record_peak()
	while state == "body":
		if _multipart_state == "start":
			var opening := "--".to_ascii_buffer() + _boundary + "\r\n".to_ascii_buffer()
			var compare_size := mini(_buffer.size(), opening.size())
			if _buffer.slice(0, compare_size) != opening.slice(0, compare_size):
				return _fail("multipart_start", "The initial multipart boundary is invalid.")
			if _buffer.size() < opening.size():
				break
			_buffer = _buffer.slice(opening.size())
			_multipart_state = "part_headers"
		elif _multipart_state == "part_headers":
			var end := _find(_buffer, PackedByteArray([13, 10, 13, 10]))
			if end < 0:
				if _buffer.size() > MAX_PART_HEADER_BYTES:
					return _fail("part_header_size", "Multipart headers are too large.")
				break
			if end + 4 > MAX_PART_HEADER_BYTES:
				return _fail("part_header_size", "Multipart headers are too large.")
			if not _parse_part_headers(_buffer.slice(0, end)) or not _open_temp():
				return snapshot()
			_buffer = _buffer.slice(end + 4)
			_multipart_state = "file"
		elif _multipart_state == "file":
			# Scan with a cursor and flush at most one contiguous span. A dense
			# sequence of false boundary prefixes must not trigger quadratic
			# buffer slicing or thousands of tiny filesystem writes per feed.
			var scan_from := 0
			var candidate := -1
			while true:
				candidate = _find(_buffer, _marker, scan_from)
				if candidate < 0 or _buffer.size() < candidate + _marker.size() + 2:
					break
				var suffix := _buffer.slice(candidate + _marker.size(), candidate + _marker.size() + 2)
				if suffix in ["\r\n".to_ascii_buffer(), "--".to_ascii_buffer()]:
					break
				scan_from = candidate + 2
			if candidate < 0:
				var count := maxi(0, _buffer.size() - (_marker.size() - 1))
				if count > 0:
					if not _write_zip(_buffer.slice(0, count)):
						return snapshot()
					_buffer = _buffer.slice(count)
				break
			if candidate > 0:
				if not _write_zip(_buffer.slice(0, candidate)):
					return snapshot()
				_buffer = _buffer.slice(candidate)
			if _buffer.size() < _marker.size() + 2:
				break
			var suffix := _buffer.slice(_marker.size(), _marker.size() + 2)
			if suffix == "\r\n".to_ascii_buffer():
				return _fail("multiple_parts", "Exactly one ZIP file part is permitted.")
			if suffix == "--".to_ascii_buffer():
				if _buffer.size() < _marker.size() + 4:
					break
				if _buffer.slice(_marker.size() + 2, _marker.size() + 4) != "\r\n".to_ascii_buffer():
					return _fail("multipart_end", "The closing multipart boundary must end with CRLF.")
				if _buffer.size() != _marker.size() + 4 or _body_received != _content_length:
					return _fail("length_conflict", "Multipart epilogues or conflicting body lengths are not accepted.")
				if zip_bytes < 22:
					return _fail("zip_size", "The uploaded ZIP is too small.")
				_file.flush()
				var error := _file.get_error()
				_file.close()
				_file = null
				if error != OK:
					return _fail("write", "The temporary ZIP could not be flushed completely.")
				_buffer.clear()
				state = "upload_ready"
				_result = {"ok": true, "event": "upload_ready", "zip_bytes": zip_bytes}
				return snapshot()
	if _body_received == _content_length and state == "body":
		return _fail("multipart_end", "The declared body ended without one complete closing boundary.")
	return snapshot()

func _parse_part_headers(raw: PackedByteArray) -> bool:
	var value := raw.get_string_from_utf8()
	if value.to_utf8_buffer() != raw:
		_fail("part_headers", "Multipart headers must use valid UTF-8.")
		return false
	var headers: Dictionary = {}
	for line: String in value.split("\r\n", true):
		if line.length() > MAX_LINE_BYTES or line.begins_with(" ") or line.begins_with("\t"):
			_fail("part_headers", "Folded or oversized multipart headers are not accepted.")
			return false
		for byte in line.to_utf8_buffer():
			if byte < 32 or byte == 127:
				_fail("part_headers", "Multipart header controls are not accepted.")
				return false
		var colon := line.find(":")
		if colon < 1 or not _token(line.substr(0, colon)):
			_fail("part_headers", "A multipart header is invalid.")
			return false
		var key := line.substr(0, colon).to_lower()
		if key not in ["content-disposition", "content-type"] or headers.has(key):
			_fail("part_headers", "Unknown or duplicate multipart headers are not accepted.")
			return false
		headers[key] = line.substr(colon + 1).strip_edges()
	var expression := RegEx.new()
	expression.compile('^form-data;[ ]*name="file";[ ]*filename="([^"\\\\/]{1,200})"$')
	var matched := expression.search(headers.get("content-disposition", ""))
	if matched == null or not matched.get_string(1).to_lower().ends_with(".zip") or matched.get_string(1).contains(":"):
		_fail("disposition", "One file field with a simple .zip filename is required.")
		return false
	if headers.has("content-type") and headers["content-type"] not in ["application/zip", "application/octet-stream", "application/x-zip-compressed"]:
		_fail("part_content_type", "The selected file must be a ZIP archive.")
		return false
	return true

func _open_temp() -> bool:
	var root := ProjectSettings.globalize_path(TEMP_ROOT)
	if _has_link_ancestor(root) or DirAccess.make_dir_recursive_absolute(root) != OK or _has_link_ancestor(root):
		_fail("temp_directory", "The private temporary directory is not safe and writable.")
		return false
	var random := Crypto.new().generate_random_bytes(24).hex_encode()
	if random.length() != 48:
		_fail("random", "A safe temporary identifier could not be generated.")
		return false
	var candidate := root.path_join("upload-" + random + ".part")
	if FileAccess.file_exists(candidate) or DirAccess.dir_exists_absolute(candidate) or _is_link(candidate):
		_fail("temp_collision", "The private temporary filename already exists.")
		return false
	_file = FileAccess.open(candidate, FileAccess.WRITE)
	if _file == null:
		_fail("write", "The private temporary ZIP could not be opened.")
		return false
	_temp_path = candidate
	return true

func _write_zip(bytes: PackedByteArray) -> bool:
	if bytes.is_empty():
		return true
	if zip_bytes + bytes.size() > MAX_ZIP_BYTES:
		_fail("zip_size", "The ZIP exceeds 64 MiB.")
		return false
	_file.store_buffer(bytes)
	file_write_calls += 1
	if _file.get_error() != OK:
		_fail("write", "The temporary ZIP could not be written completely.")
		return false
	zip_bytes += bytes.size()
	return true

func _record_peak() -> void:
	peak_buffer_bytes = maxi(peak_buffer_bytes, _buffer.size())

static func _find(bytes: PackedByteArray, pattern: PackedByteArray, start: int = 0) -> int:
	# Bounded input and boundary length (<=74) keep work bounded per feed.
	for offset in range(start, bytes.size() - pattern.size() + 1):
		if bytes[offset] != pattern[0]:
			continue
		var matches := true
		for index in range(1, pattern.size()):
			if bytes[offset + index] != pattern[index]:
				matches = false
				break
		if matches:
			return offset
	return -1

static func _token(value: String) -> bool:
	if value.is_empty():
		return false
	for byte in value.to_ascii_buffer():
		if not ((byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122) or (byte >= 48 and byte <= 57) or byte in [33, 35, 36, 37, 38, 39, 42, 43, 45, 46, 94, 95, 96, 124, 126]):
			return false
	return true

static func _digits(value: String) -> bool:
	for byte in value.to_ascii_buffer():
		if byte < 48 or byte > 57:
			return false
	return not value.is_empty()

static func _is_link(path: String) -> bool:
	var parent := DirAccess.open(path.get_base_dir())
	return parent != null and parent.is_link(path.get_file())

static func _has_link_ancestor(path: String) -> bool:
	var cursor := path
	while not cursor.is_empty() and cursor != cursor.get_base_dir():
		if _is_link(cursor):
			return true
		cursor = cursor.get_base_dir()
	return false
