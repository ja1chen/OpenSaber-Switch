extends SceneTree
var game
var bridge
var failures: Array[String] = []
var checks := 0
var startup_focus: Array[String] = []
var calls: Array[String] = []
func _initialize() -> void:
	Engine.max_fps = 120
	create_timer(30).timeout.connect(func(): push_error("TEST_TIMEOUT"); quit(2))
	call_deferred("run")
func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("CHECK_FAIL " + label)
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
func mock_response(url: String, purpose: String) -> Dictionary:
	calls.append(purpose + " " + url)
	return {"body":JSON.stringify({"docs":[]}).to_utf8_buffer()}
func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	var fields: Array[TextEdit] = []
	for name in ["Keyboard_online_search","Keyboard_highscore"]:
		var keyboard: Node = game.get_node(name)
		var field := keyboard.get_node("OQ_UI2DCanvas_TextInput/TextEdit") as TextEdit
		fields.append(field)
		field.focus_entered.connect(func(): startup_focus.append(name))
	root.add_child(game)
	await create_timer(0.5).timeout
	bridge = game.get_node("SwitchAdapter")
	check(bridge.initialized,"bridge initialized")
	check(startup_focus.is_empty(),"no hidden TextEdit focused during startup")
	for field in fields: check(not field.virtual_keyboard_enabled,"native popup disabled for original in-game keyboard")
	check(game.gamestate == game.gamestate_mapselection,"startup is song selection, not name entry")
	check(not game.highscore_keyboard.visible and not game.online_search_keyboard.visible,"no input prompt at boot")
	check(root.gui_get_focus_owner()==game.menu.songs_menu,"song selection owns initial focus")
	check(not game.map_source_dialogs.visible,"boot never opens online source chooser")
	var purpose = bridge.get("keyboard_purpose")
	check(purpose is Label,"explicit keyboard-purpose label exists")
	if purpose is Label:
		check(not purpose.visible,"purpose label hidden at boot")
		check(purpose.z_index > game.menu.z_index,"purpose draws above opaque menus")
	var keyboard = game.highscore_keyboard
	for attempt in 2:
		game.menu._on_Search_Button_button_up()
		await process_frame
		check(keyboard.visible,"local search explicitly opens")
		check(root.gui_get_focus_owner()==keyboard._keyboard._all_letter_buttons[0],"local search focuses a visible letter")
		await press(JOY_BUTTON_B)
		check(keyboard._text_edit.text.to_lower()=="q","A inserts Q via original in-game keyboard")
		keyboard._keyboard._backspace_button.grab_focus()
		await press(JOY_BUTTON_B)
		check(keyboard._text_edit.text.is_empty(),"backspace retains text editing")
		if purpose is Label: check(purpose.visible and purpose.text.begins_with("Search local"),"local search purpose is visible")
		if attempt == 0:
			keyboard._keyboard._all_letter_buttons[0].grab_focus()
			await press(JOY_BUTTON_B)
			keyboard._keyboard._enter_button.grab_focus()
			await press(JOY_BUTTON_B)
		else: await press(JOY_BUTTON_A)
		check(not keyboard.visible,"local search Enter and B dismiss")
	check(game.menu.songs_menu.item_count==3,"cancel restores original songs")
	var panel = bridge.catalog_panel
	for transport in [panel.httpreq,panel.httpdownload,panel.httpcoverdownload,panel.httppreviewdownload]:
		transport.mock_responder=mock_response
	bridge.open_catalog_sources()
	bridge.source_canvas.ui_control.beat_saver_button.pressed.emit()
	await create_timer(0.1).timeout
	for attempt in 2:
		panel._on_search_button_up()
		await create_timer(0.04).timeout
		check(game.online_search_keyboard.visible,"online search explicitly opens")
		check(root.gui_get_focus_owner()==game.online_search_keyboard._keyboard._all_letter_buttons[0],"online search focuses visible key")
		if purpose is Label: check(purpose.visible and purpose.text.begins_with("Search BeatSaver"),"online search purpose is visible")
		if attempt == 0:
			await press(JOY_BUTTON_B)
			game.online_search_keyboard._keyboard._enter_button.grab_focus()
			await press(JOY_BUTTON_B)
		else: await press(JOY_BUTTON_A)
		await process_frame
		check(not game.online_search_keyboard.visible,"online Enter and B dismiss")
		check(bridge.catalog_canvas.visible,"online keyboard dismissal preserves catalog")
	check(calls.size() >= 2,"online Enter retains mocked search request")
	bridge._cancel()
	bridge._cancel()
	var map = load("res://game/Map.gd")
	var info = game.menu._all_songs[0]
	var diff = info.difficulty_beatmaps[0]
	map.load_beatmap(info,diff,JSON.parse_string(FileAccess.get_file_as_string(info.filepath+diff.beatmap_filename)))
	root.get_node("Scoreboard").points=42
	game._transition_game_state(game.gamestate_newhighscore)
	await create_timer(0.05).timeout
	check(keyboard.visible,"new record explicitly opens original name keyboard")
	check(keyboard._text_edit.text=="Switch Player","default record name retained")
	check(root.gui_get_focus_owner()==keyboard._keyboard._enter_button,"record name focuses visible Enter")
	if purpose is Label: check(purpose.visible and purpose.text.begins_with("New record"),"name purpose is visible")
	await press(JOY_BUTTON_A)
	check(game.gamestate==game.gamestate_mapcomplete,"B skips name without exiting game")
	game._transition_game_state(game.gamestate_newhighscore)
	await create_timer(0.05).timeout
	await press(JOY_BUTTON_B)
	check(game.gamestate==game.gamestate_mapcomplete,"A confirms original highscore Enter")
	check(game.menu.songs_menu.item_count==3,"name input never filters local songs")
	check(startup_focus.is_empty(),"all explicit flows use button focus, no TextEdit auto-focus")
	print("KEYBOARD_033_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"native_applet_executed":false,"startup_text_focus_events":startup_focus,"mock_calls":calls.size()}))
	for node in root.find_children("*", "", true, false):
		if node is AudioStreamPlayer or node is AudioStreamPlayer3D or node is AudioStreamPlayer2D:
			node.stop()
			node.stream = null
	game.queue_free()
	call_deferred("finish")

func finish() -> void:
	await create_timer(0.15).timeout
	await process_frame
	quit(0 if failures.is_empty() else 1)
