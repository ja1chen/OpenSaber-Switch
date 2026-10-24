extends SceneTree
const Transport = preload("res://switch_adapter/catalog_http.gd")
const Policy = preload("res://switch_adapter/catalog_policy.gd")
var result: Dictionary = {}
var requests: Array[String] = []
func _initialize() -> void:
	create_timer(40.0).timeout.connect(func(): print(JSON.stringify({"suite":"public-metadata-cover","result":"TIMEOUT","requests":requests})); quit(2))
	_run.call_deferred()
func _run() -> void:
	var transport := Transport.new()
	root.add_child(transport)
	transport.network_allowed = true
	var proxy := OS.get_environment("HTTPS_PROXY")
	var expression := RegEx.new()
	expression.compile("^http://([^/:@]+):([0-9]+)/?$")
	var match_result := expression.search(proxy)
	if match_result != null:
		transport.proxy_host = match_result.get_string(1)
		transport.proxy_port = int(match_result.get_string(2))

	transport.request_completed.connect(func(status:int,code:int,_headers:PackedStringArray,body:PackedByteArray): result={"status":status,"code":code,"body":body})
	var url := Policy.request_url("list",0,"plays")
	requests.append(url)
	transport.request(url)
	while result.is_empty(): await process_frame
	if result.status != 0:
		print(JSON.stringify({"suite":"public-metadata-cover","ok":false,"status":result.status,"http":result.code,"error":transport.last_error,"requests":requests})); quit(1); return
	var page := Policy.parse_page(result.body)
	if not page.ok or page.docs.is_empty():
		print(JSON.stringify({"suite":"public-metadata-cover","ok":false,"page":page,"requests":requests})); quit(1); return
	var count: int = page.docs.size()
	var cover: String = page.docs[0].versions[0].coverURL
	result = {}
	transport.purpose = "cover"
	requests.append(cover)
	transport.request(cover)
	while result.is_empty(): await process_frame
	var good: bool = result.status == 0 and Policy.safe_jpeg(result.body)
	print(JSON.stringify({"suite":"public-metadata-cover","ok":good,"maps":count,"cover_bytes":result.body.size(),"cover_status":result.status,"cover_http":result.code,"requests":requests,"music_downloaded":false}))
	transport.queue_free()
	await process_frame
	quit(0 if good else 1)
