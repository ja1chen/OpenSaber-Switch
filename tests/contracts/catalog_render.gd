extends SceneTree
var game
var bridge
var panel
var calls: Array[String] = []
var failures: Array[String] = []
var checks := 0
const HASH := "0123456789abcdef0123456789abcdef01234567"
func _initialize() -> void:
	Engine.max_fps = 120
	create_timer(30.0).timeout.connect(func(): push_error("TEST_TIMEOUT"); quit(2))
	_run.call_deferred()
func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error(label)
func _mock(url: String, purpose: String) -> Dictionary:
	calls.append(purpose + " " + url)
	if purpose == "metadata":
		var song := {"name":"Original adapter fixture", "metadata":{"songName":"Own test", "songAuthorName":"dot", "levelAuthorName":"Offline fixture", "duration":1.0}, "uploader":{"id":7}, "versions":[{"hash":HASH,"state":"Published","diffs":[{"difficulty":"Normal","characteristic":"Standard"}],"downloadURL":"https://cdn.beatsaver.com/"+HASH+".zip","coverURL":"https://cdn.beatsaver.com/"+HASH+".jpg","previewURL":"https://cdn.beatsaver.com/"+HASH+".mp3"}]}
		return {"body":JSON.stringify({"docs":[song]}).to_utf8_buffer()}
	if purpose == "cover":
		var image := Image.create(2,2,false,Image.FORMAT_RGB8)
		image.fill(Color.BLUE)
		return {"body":image.save_jpg_to_buffer()}
	if purpose == "archive": return {"body":FileAccess.get_file_as_bytes("res://catalog-fixtures/valid_root.zip")}
	return {"code":404,"body":PackedByteArray()}
func _run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.0).timeout
	bridge = game.get_node("SwitchAdapter")
	panel = bridge.catalog_panel
	check(bridge.initialized,"original scene initialized")
	check(not game.map_source_dialogs.visible,"no online modal on boot")
	for transport in [panel.httpreq,panel.httpdownload,panel.httpcoverdownload,panel.httppreviewdownload]:
		check(not transport.network_allowed,"no network on boot")
		transport.mock_responder = _mock
	panel.allow_music_requests = false
	bridge.open_catalog_sources()
	check(bridge.source_canvas.visible,"original source chooser opens")
	await capture("catalog-original-sources")
	bridge.source_canvas.ui_control._on_BeatSaverButton_pressed()
	await create_timer(0.1).timeout
	check(bridge.catalog_canvas.visible,"original BeatSaver canvas opens")
	check(panel.song_data.size()==1 and panel.item_list.item_count==1,"original list uses sanitized mock response")
	check(calls.size()==2,"metadata + self-authored cover only")
	await capture("catalog-original-list")
	panel._on_ItemList_item_selected(0)
	await process_frame
	check(calls.size()==2,"metadata-only mode never previews third-party music")
	check(panel.get_node("song_data").bbcode_enabled==false,"untrusted descriptions cannot inject BBCode")
	panel._on_gotoMapsBy_pressed()
	await create_timer(0.1).timeout
	check(panel.prev_request.type=="uploader" and calls.any(func(value:String): return value.contains("/uploader/7/0")),"original mapper list")
	panel._on_back_pressed()
	await create_timer(0.1).timeout
	check(panel.prev_request.type=="list","original back stack")
	panel._text_input_enter("own & song")
	await create_timer(0.1).timeout
	check(calls[-2].contains("own%20%26%20song"),"original search URL encoding")
	panel._on_ItemList_item_selected(0)
	panel.allow_music_requests = true # Archive transport is still the own fixture mock.
	panel._on_download_button_up()
	panel._on_download_button_up()
	check(panel.downloading.size()==1,"duplicate download not queued")
	var deadline := Time.get_ticks_msec()+5000
	while panel._download_active and Time.get_ticks_msec()<deadline: await process_frame
	check(not panel._download_active,"self-authored archive install terminates")
	check(panel.label.text.begins_with("Installed:"),"installer reports success")
	check(game.menu._all_songs.size()==4,"successful install rescans original local menu")
	check(panel.downloading.is_empty(),"download queue drained")
	bridge._cancel()
	check(not bridge.catalog_canvas.visible and bridge.source_canvas.visible,"B catalog returns to source chooser")
	bridge._cancel()
	check(not game.map_source_dialogs.visible,"B chooser returns to songs without exit")
	check(bridge.menu_controls.has(game.menu.delete_button),"delete button participates in navigation")
	game.menu._select_song(0)
	await process_frame
	check(game.highscore_canvas.visible,"selected difficulty leaderboard no longer suppressed")
	await capture("catalog-local-rankings")
	print(JSON.stringify({"suite":"original-catalog-offline-flow","checks":checks,"failures":failures,"network_requests":0,"mock_calls":calls}))
	for node in root.find_children("*", "AudioStreamPlayer", true, false):
		node.stop()
		node.stream = null
	await create_timer(0.1).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

func capture(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://reports"))
	root.get_texture().get_image().save_png("user://reports/"+name+".png")
