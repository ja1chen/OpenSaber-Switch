extends SceneTree
var game
var bridge
var panel
var calls: Array[String] = []
var failures: Array[String] = []
var checks := 0
var invalid_archive := false
var fixture_dir := ""
const HASH := "0123456789abcdef0123456789abcdef01234567"
func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fixtures="): fixture_dir = arg.trim_prefix("--fixtures=")
	if fixture_dir.is_empty(): fixture_dir = get_script().resource_path.get_base_dir().path_join("fixtures")
	Engine.max_fps = 120
	create_timer(30.0).timeout.connect(func(): push_error("TEST_TIMEOUT"); quit(2))
	_run.call_deferred()
func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error(label)
func press(button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event = InputEventJoypadButton.new()
	event.button_index = button
	Input.parse_input_event(event)
	await process_frame
func _mock(url: String, purpose: String) -> Dictionary:
	calls.append(purpose + " " + url)
	if purpose == "metadata":
		var song := {"name":"Original adapter fixture", "metadata":{"songName":"Own test", "songAuthorName":"dot", "levelAuthorName":"Offline fixture", "duration":1.0}, "uploader":{"id":7}, "versions":[{"hash":HASH,"state":"Published","diffs":[{"difficulty":"Normal","characteristic":"Standard"}],"downloadURL":"https://cdn.beatsaver.com/"+HASH+".zip","coverURL":"https://cdn.beatsaver.com/"+HASH+".jpg","previewURL":"https://cdn.beatsaver.com/"+HASH+".mp3"}]}
		return {"body":JSON.stringify({"docs":[song]}).to_utf8_buffer()}
	if purpose == "cover":
		var image := Image.create(2,2,false,Image.FORMAT_RGB8)
		image.fill(Color.BLUE)
		return {"body":image.save_jpg_to_buffer()}
	if purpose == "preview": return {"body":FileAccess.get_file_as_bytes(fixture_dir.path_join("catalog/silence.mp3"))}
	if purpose == "archive": return {"body":"invalid ZIP".to_utf8_buffer() if invalid_archive else FileAccess.get_file_as_bytes(fixture_dir.path_join("song_install/valid_root.zip"))}
	return {"code":404,"body":PackedByteArray()}
func _run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	while not game._startup_loading.finished: await process_frame
	while not game.menu._startup_preview_ready: await process_frame
	bridge = game.get_node("SwitchAdapter")
	panel = bridge.catalog_panel
	check(FileAccess.get_file_as_bytes(fixture_dir.path_join("catalog/silence.mp3")).size() > 0, "self-authored preview fixture available")
	check(FileAccess.get_file_as_bytes(fixture_dir.path_join("song_install/valid_root.zip")).size() > 0, "self-authored archive fixture available")
	check(bridge.initialized,"original scene initialized")
	check(not game.map_source_dialogs.visible,"no online modal on boot")
	for transport in [panel.httpreq,panel.httpdownload,panel.httpcoverdownload,panel.httppreviewdownload]:
		check(not transport.network_allowed,"no network on boot")
		transport.mock_responder = _mock
	panel.allow_music_requests = false
	await press(JOY_BUTTON_RIGHT_SHOULDER)
	check(bridge.source_canvas.visible,"original source chooser opens")
	await process_frame
	check(root.gui_get_focus_owner()==bridge.source_canvas.ui_control.beat_saver_button,"source button receives controller focus")
	await press(JOY_BUTTON_B)
	await create_timer(0.1).timeout
	check(bridge.catalog_canvas.visible,"original BeatSaver canvas opens")
	check(panel.song_data.size()==1 and panel.item_list.item_count==1,"original list uses sanitized mock response")
	check(calls.size()==2,"metadata + self-authored cover only")
	check(root.gui_get_focus_owner()==panel.item_list,"original online list receives focus")
	panel._on_search_button_up()
	await process_frame
	await press(JOY_BUTTON_B)
	check(bridge.online_keyboard._text_edit.text.to_lower()=="q","online original keyboard A enters Q")
	await press(JOY_BUTTON_A)
	check(not bridge.online_keyboard.visible and bridge.catalog_canvas.visible,"B cancels online keyboard before catalog")
	panel._on_ItemList_item_selected(0)
	await create_timer(0.1).timeout
	check(calls.size()==2,"metadata-only mode never previews third-party music")
	check(panel.get_node("song_data").bbcode_enabled==false,"untrusted descriptions cannot inject BBCode")
	panel.prev_request.page = 1
	panel.update_list(panel.prev_request)
	await create_timer(0.1).timeout
	check(panel.song_data.size()==2 and panel.item_list.item_count==2,"original next page appends results")
	check(panel.prev_page_available==1 and panel.next_page_available==2,"original page state advances")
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
	panel._on_ItemList_item_selected(0)
	await create_timer(0.1).timeout
	check(game.menu.song_preview.stream is AudioStreamMP3 and game.menu.song_preview.stream.get_length()>0.0,"own MP3 preview decodes under current engine")
	check(game.menu.song_preview.playing,"own MP3 preview reaches original audio player")
	check(calls[-1].begins_with("preview "),"preview uses own mock only")
	panel._on_download_button_up()
	var cancelled_path: String = panel._download_temp
	panel.cancel_downloads()
	await process_frame
	check(not panel._download_active and panel.downloading.is_empty(),"cancel drains pending archive without install")
	check(not FileAccess.file_exists(cancelled_path),"cancel removes only owned temporary archive")
	invalid_archive = true
	panel._on_download_button_up()
	var invalid_deadline := Time.get_ticks_msec()+5000
	while panel._download_active and Time.get_ticks_msec()<invalid_deadline: await process_frame
	check(not panel._download_active and not panel.label.text.begins_with("Installed:"),"invalid archive reports failure through original UI")
	check(game.menu._all_songs.size()==3,"invalid archive preserves existing library")
	invalid_archive = false
	panel._on_download_button_up()
	panel._on_download_button_up()
	check(panel.downloading.size()==1,"duplicate download not queued")
	var deadline := Time.get_ticks_msec()+5000
	while panel._download_active and Time.get_ticks_msec()<deadline: await process_frame
	if not panel.label.text.begins_with("Installed:"): print("TEST_INSTALL_STATUS ", panel.label.text)
	check(not panel._download_active,"self-authored archive install terminates")
	check(panel.label.text.begins_with("Installed:"),"installer reports success")
	check(game.menu._all_songs.size()==4,"successful install rescans original local menu")
	check(panel.downloading.is_empty(),"download queue drained")
	await press(JOY_BUTTON_A)
	check(not bridge.catalog_canvas.visible and bridge.source_canvas.visible,"B catalog returns to source chooser")
	check(not game.menu.song_preview.playing,"B close stops preview")
	await press(JOY_BUTTON_A)
	check(not game.map_source_dialogs.visible,"B chooser returns to songs without exit")
	check(bridge.menu_controls.has(game.menu.delete_button),"delete button participates in navigation")
	var installed_index := -1
	for i in range(game.menu._currently_selected_songlist_ref.size()):
		if game.menu._currently_selected_songlist_ref[i].filepath.begins_with("user://"):
			installed_index = i
	check(installed_index >= 0,"own installed fixture is selectable")
	if installed_index >= 0:
		game.menu._select_song(installed_index)
		var installed_path: String = game.menu._currently_selected_songlist_ref[installed_index].filepath
		game.menu.delete_button.grab_focus()
		await press(JOY_BUTTON_B)
		check(game.menu.delete_button.text == "Sure?","first A requests original deletion confirmation")
		await press(JOY_BUTTON_A)
		check(game.menu.delete_button.text in ["Delete", "Y  Delete"] and FileAccess.file_exists(installed_path + "Info.dat"),"B cancels deletion and preserves own fixture")
		await press(JOY_BUTTON_B)
		await press(JOY_BUTTON_B)
		check(not DirAccess.dir_exists_absolute(installed_path) and game.menu._all_songs.size() == 3,"second A deletes only own installed fixture and rescans")
	game.menu._select_song(0)
	await process_frame
	check(game.menu.delete_button.disabled,"bundled songs cannot be deleted")
	check(game.highscore_canvas.visible,"selected difficulty leaderboard no longer suppressed")
	print(JSON.stringify({"suite":"original-catalog-offline-flow","checks":checks,"failures":failures,"network_requests":0,"mock_calls":calls}))
	for node in root.find_children("*", "AudioStreamPlayer", true, false):
		node.stop()
		node.stream = null
	await create_timer(0.1).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
