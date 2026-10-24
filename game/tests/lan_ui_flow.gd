extends SceneTree
var checks := 0
var failures: Array[String] = []
var enumerations := 0
var mock: MockTransport
class MockTransport extends Node:
	signal finished(result: Dictionary)
	signal song_installed(result: Dictionary)
	signal session_started(result: Dictionary)
	signal status_changed(state: Dictionary)
	var starts := 0
	var cancels := 0
	var phase := "disabled"
	var selected := ""
	var completion_pending := false
	func status() -> Dictionary: return {"phase":phase,"expires_ms":Time.get_ticks_msec()+120000,"listener_started":false,"completion_pending":completion_pending}
	func start_explicit(address: String, port: int) -> Dictionary:
		starts += 1
		selected = address+":"+str(port)
		phase = "waiting"
		var result := {"ok":true,"url":"http://"+selected+"/import/FAKE-TEST-ONLY","listener_started":false}
		session_started.emit(result)
		status_changed.emit(status())
		return result
	func cancel() -> void:
		cancels += 1
		phase = "disabled"
		status_changed.emit(status())
		finished.emit({"ok":false,"code":"cancelled","error":"Cancelled"})
	func shutdown() -> void: cancel()
	func pause_import() -> void: cancel()
func _initialize() -> void:
	Engine.max_fps=120
	_run.call_deferred()
func check(value: bool,label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error(label)
func press(button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index=button
	event.pressed=true
	Input.parse_input_event(event)
	await process_frame
	event=InputEventJoypadButton.new()
	event.button_index=button
	Input.parse_input_event(event)
	await process_frame
func addresses() -> PackedStringArray:
	enumerations += 1
	return PackedStringArray(["0.0.0.0","127.0.0.1","8.8.8.8","192.168.1.50","192.168.01.2","10.0.0.4","192.168.1.50","::1"])
func _run() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(0.8).timeout
	var bridge = game.get_node("SwitchAdapter")
	var panel = bridge.lan_panel
	panel.transport_factory=func(): mock=MockTransport.new(); return mock
	check(panel.transport==null and not panel.visible,"boot creates no upload transport or listener")
	check(enumerations==0,"boot does not enumerate local interfaces")
	check(bridge.upload_button in bridge.menu_controls,"local upload reachable in horizontal menu navigation")
	panel.address_provider=func(): return PackedStringArray(["127.0.0.1"])
	bridge.open_local_upload()
	check(panel.start_button.disabled and panel.transport==null,"first opening without private IP needs no transport or fallback")
	panel.cancel_and_close()
	panel.address_provider=addresses
	game.menu.delete_button.text="Sure?" # A hidden original menu must never intercept B in this modal.
	bridge.upload_button.grab_focus()
	await press(JOY_BUTTON_B)
	check(panel.visible and panel.transport==null,"A opens page without starting transport")
	check(enumerations==1,"enter page explicitly enumerates local interfaces once")
	check(panel._addresses==["10.0.0.4","192.168.1.50"],"only canonical private IPv4, sorted and unique")
	check(panel.address_picker.item_count==2,"both private local choices are shown")
	check(not bridge.catalog_button.visible and not game.menu.is_visible_in_tree(),"upload modal hides song and online UI behind it")
	panel.address_picker.grab_focus()
	await press(JOY_BUTTON_B)
	check(panel.address_picker.get_popup().visible,"A opens local address dropdown")
	await press(JOY_BUTTON_A)
	check(panel.visible and not panel.address_picker.get_popup().visible,"B dismisses dropdown before closing upload page")
	panel.start_button.grab_focus()
	await press(JOY_BUTTON_B)
	check(mock.starts==1 and mock.selected=="10.0.0.4:45800","explicit Start alone begins selected-address mock")
	check(panel.start_button.disabled and panel.address_picker.disabled,"active session cannot be restarted or moved")
	check(panel.url_label.text.ends_with("FAKE-TEST-ONLY"),"temporary URL appears only while active")
	bridge.open_catalog_sources()
	check(not game.map_source_dialogs.visible and panel.visible,"online catalog cannot start while local installation service is active")
	await press(JOY_BUTTON_A)
	check(not panel.visible and mock.phase=="disabled" and mock.cancels==1,"B closes and cancels upload instead of quitting")
	check(game.menu.delete_button.text=="Sure?","active upload B did not get consumed by hidden delete confirmation")
	game.menu.delete_button.text="Delete"
	check(panel.url_label.text.is_empty(),"closing clears temporary URL")
	check(root.gui_get_focus_owner()==bridge.upload_button,"closing returns focus to Local upload")
	mock.completion_pending=true
	bridge.open_catalog_sources()
	check(not game.map_source_dialogs.visible,"online catalog waits for pending local terminal notification")
	mock.completion_pending=false
	bridge.catalog_panel._download_active=true
	bridge.open_local_upload()
	check(not panel.visible,"local service cannot enter while an online download/install is active")
	bridge.catalog_panel._download_active=false
	bridge.open_local_upload()
	await process_frame
	check(mock.starts==1,"reopening does not restart listener automatically")
	panel.start_explicit()
	game._settings_button()
	await process_frame
	await process_frame
	check(not panel.visible and mock.phase=="disabled","leaving selection for settings cancels upload")
	game._on_settings_Panel_apply()
	bridge.open_local_upload()
	panel.start_explicit()
	panel._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(mock.phase=="disabled" and panel.url_label.text.is_empty(),"focus loss cancels session and clears URL")
	panel.cancel_and_close()
	panel.address_provider=func(): return PackedStringArray(["::1","127.0.0.1"])
	bridge.open_local_upload()
	check(panel.start_button.disabled and panel.address_picker.disabled,"no private IPv4 means disabled start, no fallback")
	panel.cancel_and_close()
	var installer=load("res://switch_adapter/safe_song_install.gd").new()
	var fixture=get_script().resource_path.get_base_dir()+"/fixtures/song_install/valid_root.zip"
	var result: Dictionary=installer.install_zip(fixture)
	check(result.ok,"self-authored fixture installs locally for rescan integration test")
	if result.ok:
		mock.song_installed.emit(result)
		check(game.menu._all_songs.size()==4,"committed upload signal rescans original song list")
	panel.shutdown()
	check(mock.phase=="disabled","shutdown leaves mock inactive")
	mock.finished.emit({"ok":true,"code":"installed","cleanup_warning":"TEST cleanup remains; further uploads blocked"})
	check(panel.status_label.text.contains("TEST cleanup remains"),"successful commit still displays cleanup warning")
	check(panel.start_button.disabled,"cleanup warning keeps restart disabled")
	bridge.open_local_upload()
	check(panel.start_button.disabled and panel.status_label.text.contains("cleanup"),"cleanup lockout is visible after reopening")
	panel.cancel_and_close()
	print("LAN_UI_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"mock_transport_only":true,"network_requests":0,"actual_listener_started":false,"hardware_verified":false}))
	game.get_node("SwitchAdapter").request_exit()
	if not failures.is_empty(): quit(1)
