extends Node
## Own transport boundary for the restored upstream catalog UI.
## Disabled until an explicit user action enables it. Mocks never fall through.
const Policy = preload("res://switch_adapter/catalog_policy.gd")
signal request_started(url: String, purpose: String)
signal request_completed(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray)
var network_allowed := false
# Optional per-client proxy. Empty in the shipped game; cloud tests can use the
# already configured environment proxy without changing OS network settings.
var proxy_host := ""
var proxy_port := 0
var mock_responder := Callable()
var purpose := "metadata"
var use_threads := true
var download_file := ""
var last_error := ""
var _generation := 0
var _active: HTTPRequest

func request(url: String) -> Error:
	cancel_request()
	last_error = ""
	if not Policy.allows_url(url, purpose):
		last_error = "Unapproved catalog URL"
		_fail.call_deferred(_generation, HTTPRequest.RESULT_REQUEST_FAILED)
		return ERR_INVALID_PARAMETER
	if purpose == "archive" and not _safe_download_target(download_file):
		last_error = "Archive requires an owned temporary path"
		_fail.call_deferred(_generation, HTTPRequest.RESULT_REQUEST_FAILED)
		return ERR_INVALID_PARAMETER
	if mock_responder.is_valid():
		var response: Variant = mock_responder.call(url, purpose)
		_complete_mock.call_deferred(_generation, response)
		return OK
	if not network_allowed:
		last_error = "Network is disabled until explicitly requested"
		_fail.call_deferred(_generation, HTTPRequest.RESULT_REQUEST_FAILED)
		return ERR_UNAUTHORIZED
	_active = HTTPRequest.new()
	_active.use_threads = use_threads
	_active.timeout = 30.0 if purpose == "archive" else 15.0
	_active.max_redirects = 0
	_active.body_size_limit = Policy.LIMITS[purpose]
	_active.accept_gzip = false
	if not proxy_host.is_empty() and proxy_port > 0:
		_active.set_https_proxy(proxy_host, proxy_port)
	if purpose == "archive": _active.download_file = download_file
	add_child(_active)
	_active.request_completed.connect(_complete.bind(_generation), CONNECT_ONE_SHOT)
	request_started.emit(url, purpose)
	var error := _active.request(url, PackedStringArray(["User-Agent: OpenSaberSwitch/0.3.2-dev", "Accept: application/json" if purpose == "metadata" else "Accept: */*"]))
	if error != OK:
		last_error = "Could not start HTTPS request (%d)" % error
		_fail.call_deferred(_generation, HTTPRequest.RESULT_CANT_CONNECT)
	return error

func cancel_request() -> void:
	_generation += 1
	if is_instance_valid(_active):
		_active.cancel_request()
		_active.queue_free()
	_active = null

func _fail(generation: int, result: int) -> void:
	if generation != _generation: return
	if is_instance_valid(_active): _active.queue_free()
	_active = null
	request_completed.emit(result, 0, PackedStringArray(), PackedByteArray())

func _complete_mock(generation: int, raw: Variant) -> void:
	if generation != _generation: return
	if not raw is Dictionary:
		last_error = "Invalid mock response"
		_fail(generation, HTTPRequest.RESULT_REQUEST_FAILED)
		return
	var body: Variant = raw.get("body", PackedByteArray())
	if not body is PackedByteArray:
		last_error = "Invalid mock body"
		_fail(generation, HTTPRequest.RESULT_REQUEST_FAILED)
		return
	if body.size() > Policy.LIMITS[purpose]:
		last_error = "Response exceeds size limit"
		_fail(generation, HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED)
		return
	var code := int(raw.get("code", 200))
	var result := int(raw.get("result", HTTPRequest.RESULT_SUCCESS))
	if purpose == "archive" and result == HTTPRequest.RESULT_SUCCESS and code == 200:
		var file := FileAccess.open(download_file, FileAccess.WRITE)
		if file == null:
			_fail(generation, HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN)
			return
		file.store_buffer(body)
		file.close()
		body = PackedByteArray()
	_complete(result, code, PackedStringArray(), body, generation)

func _complete(result: int, code: int, headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if generation != _generation: return
	if is_instance_valid(_active): _active.queue_free()
	_active = null
	if result != HTTPRequest.RESULT_SUCCESS:
		last_error = "HTTPS transport failed (result %d)" % result
	elif code != 200:
		last_error = "Catalog HTTP %d%s" % [code, " (try again later)" if code == 429 else ""]
		result = HTTPRequest.RESULT_REQUEST_FAILED
	if body.size() > Policy.LIMITS[purpose]:
		last_error = "Response exceeds size limit"
		result = HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED
	if result != HTTPRequest.RESULT_SUCCESS: body = PackedByteArray()
	request_completed.emit(result, code, headers, body)

static func _safe_download_target(path: String) -> bool:
	if not path.begins_with("user://OpenSaber/temp/catalog-") or not path.ends_with(".zip"): return false
	var name := path.trim_prefix("user://OpenSaber/temp/")
	return name.is_valid_filename() and "/" not in name and "\\" not in name and ".." not in name

func _exit_tree() -> void:
	cancel_request()
