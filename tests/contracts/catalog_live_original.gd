extends SceneTree
var game
var panel
var request_events: Array[Dictionary] = []
var completed: Array[Dictionary] = []
var deadline := 0
func _initialize() -> void:
	Engine.max_fps = 120
	create_timer(45.0).timeout.connect(func(): print(JSON.stringify({"suite":"original-ui-public-metadata-cover","ok":false,"error":"timeout","requests":request_events})); quit(2))
	_run.call_deferred()
func _run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.0).timeout
	var bridge = game.get_node("SwitchAdapter")
	panel = bridge.catalog_panel
	panel.allow_music_requests = false
	var expression := RegEx.new()
	expression.compile("^http://([^/:@]+):([0-9]+)/?$")
	var proxy := expression.search(OS.get_environment("HTTPS_PROXY"))
	for transport in [panel.httpreq,panel.httpcoverdownload,panel.httpdownload,panel.httppreviewdownload]:
		if proxy != null:
			transport.proxy_host = proxy.get_string(1)
			transport.proxy_port = int(proxy.get_string(2))
		transport.request_started.connect(func(url:String,purpose:String): request_events.append({"url":url,"purpose":purpose}))
		transport.request_completed.connect(func(result:int,code:int,_headers:PackedStringArray,body:PackedByteArray): completed.append({"result":result,"code":code,"bytes":body.size()}))
	bridge.open_catalog_sources()
	bridge.source_canvas.ui_control._on_BeatSaverButton_pressed()
	deadline = Time.get_ticks_msec()+30000
	while (panel.song_data.is_empty() or completed.size()<2) and Time.get_ticks_msec()<deadline: await process_frame
	var has_maps: bool = not panel.song_data.is_empty()
	if has_maps: panel._on_ItemList_item_selected(0)
	panel.httpcoverdownload.cancel_request() # One completed public cover is sufficient for this probe.
	await process_frame
	var unexpected := false
	for event in request_events:
		if event.purpose not in ["metadata","cover"]: unexpected = true
	var good: bool = has_maps and completed.size()>=2 and completed[0].code==200 and completed[1].code==200 and not unexpected
	print(JSON.stringify({"suite":"original-ui-public-metadata-cover","ok":good,"maps":panel.song_data.size(),"completed":completed,"requests":request_events,"music_downloaded":false,"error":panel.label.text if not good else ""}))
	for node in root.find_children("*", "AudioStreamPlayer", true, false):
		node.stop()
		node.stream = null
	await create_timer(0.1).timeout
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if good else 1)
