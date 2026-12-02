extends SceneTree

const HASH := "0123456789abcdef0123456789abcdef01234567"
var game
var bridge
var browser
var panel
var checks := 0
var failures: Array[String] = []
var metadata_requests: Array[String] = []
var screenshot_dir := ""

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func frames(count: int = 3) -> void:
	for i in count:
		await process_frame
		await physics_frame

func stick(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)
	await frames()

func button(index: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = index
	event.pressed = pressed
	Input.parse_input_event(event)
	await frames()

func tap(index: int) -> void:
	await button(index, true)
	await button(index, false)

func shot(name: String) -> void:
	if screenshot_dir.is_empty(): return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(screenshot_dir.path_join(name + ".png"))

func selected(list: ItemList) -> int:
	var indices := list.get_selected_items()
	return indices[0] if not indices.is_empty() else -1

func mock_response(url: String, purpose: String) -> Dictionary:
	if purpose != "metadata": return {"code": 404, "body": PackedByteArray()}
	metadata_requests.append(url)
	var page := url.get_file().to_int()
	var docs: Array[Dictionary] = []
	if page < 4:
		for i in 20:
			var title := "Offline fixture %02d" % (page * 20 + i)
			docs.append({"name":title, "metadata":{"songName":title, "songAuthorName":"Test", "levelAuthorName":"Fixture", "duration":1.0}, "uploader":{"id":7}, "versions":[{"hash":HASH,"state":"Published","diffs":[{"difficulty":"Normal","characteristic":"Standard"}],"downloadURL":"https://cdn.beatsaver.com/"+HASH+".zip","coverURL":"https://cdn.beatsaver.com/"+HASH+".jpg","previewURL":"https://cdn.beatsaver.com/"+HASH+".mp3"}]})
	return {"body": JSON.stringify({"docs":docs}).to_utf8_buffer()}

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshot_dir = arg.trim_prefix("--screenshots=")
	Engine.max_fps = 120
	create_timer(45.0).timeout.connect(func(): push_error("MENU_NAVIGATION_TIMEOUT"); quit(2))
	_run.call_deferred()

func _run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	while not game._startup_loading.finished: await frames(1)
	bridge = game.get_node("SwitchAdapter")
	browser = bridge.home_browser
	panel = bridge.catalog_panel
	panel.allow_music_requests = false
	for transport in [panel.httpreq, panel.httpcoverdownload, panel.httppreviewdownload, panel.httpdownload]:
		transport.mock_responder = mock_response
	browser.select_tab(1)
	await frames()
	bridge.source_canvas.ui_control._on_BeatSaverButton_pressed()
	await frames(12)
	var list: ItemList = panel.item_list
	check(panel.song_data.size() == 20 and list.item_count == 20, "online fixture page loaded through original panel")
	check(panel.mode_button.text == "Refresh popular" and panel.get_node("search").text == "X  Search" and panel.get_node("download").text == "Y  Download", "popular refresh and online shortcuts are labelled")
	check(root.gui_get_focus_owner() == list, "online list receives initial focus")
	await shot("online-populated")
	var page_zero := "https://api.beatsaver.com/maps/plays/0"
	var prior_requests := metadata_requests.count(page_zero)
	var prior_stack: int = panel.back_stack.size()
	var loading: Array[String] = []
	panel.mode_button.button_up.connect(func(): loading.append(panel.label.text))
	panel.mode_button.grab_focus()
	await tap(JOY_BUTTON_B)
	await frames(8)
	check(metadata_requests.count(page_zero) == prior_requests + 1 and panel.song_data.size() == 20, "A refreshes the popular list")
	check(not loading.is_empty() and loading[0] == "Loading popular songs...", "popular refresh displays a loading status")
	check(panel.back_stack.size() == prior_stack, "refreshing the same list does not duplicate navigation history")
	list.grab_focus()
	await tap(JOY_BUTTON_X)
	check(panel.label.text == "Select a song first" and panel.downloading.is_empty(), "Y explains that a song is required")
	await tap(JOY_BUTTON_Y)
	check(bridge.online_keyboard.visible, "X opens online search from the list")
	await tap(JOY_BUTTON_X)
	check(bridge.online_keyboard.visible and panel.downloading.is_empty(), "keyboard owns input and Y does not start a download")
	bridge._cancel()
	await frames()
	panel._text_input_enter("fixture")
	await frames(8)
	check(panel.mode_button.text == "Show popular" and panel.prev_request.type == "text_search", "search results offer a clear way back to popular")
	panel.mode_button.grab_focus()
	await tap(JOY_BUTTON_B)
	await frames(8)
	check(panel.prev_request.type == "list" and panel.mode_button.text == "Refresh popular", "A returns from search to the popular list")
	list.grab_focus()
	await stick(JOY_AXIS_LEFT_Y, 0.9)
	check(selected(list) == 0 and panel.item_selected == 0, "first down selects the first online song and details")
	await stick(JOY_AXIS_LEFT_Y, 0.95)
	check(selected(list) == 0, "held online stick does not skip songs")
	await stick(JOY_AXIS_LEFT_Y, 0)
	await stick(JOY_AXIS_LEFT_Y, 0.9)
	check(selected(list) == 1 and panel.item_selected == 1, "down selects the next online song")
	await stick(JOY_AXIS_LEFT_Y, 0)
	await tap(JOY_BUTTON_X)
	check(panel.label.text == "Music requests disabled in metadata-only validation" and panel.downloading.is_empty(), "Y invokes download for the selected song without network in this fixture")
	var page_size: int = browser._list_page_size(list)
	check(page_size > 0 and page_size < 20, "online page size uses visible rows")
	# Keep auto-prefetch out of this part so the next-page boundary is explicit.
	panel.next_page_available = -1
	var last_page := floori(19.0 / page_size)
	for page in range(1, last_page + 1):
		await stick(JOY_AXIS_LEFT_X, 0.9)
		check(selected(list) == page * page_size and root.gui_get_focus_owner() == list, "right selects online page %d without losing list focus" % page)
		await stick(JOY_AXIS_LEFT_X, 0)
	var last_index := selected(list)
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(selected(list) == last_index, "right stays on last page when no next page is available")
	await stick(JOY_AXIS_LEFT_X, 0)
	panel.next_page_available = 1
	await stick(JOY_AXIS_LEFT_X, 0.9)
	await frames(12)
	check(panel.song_data.size() >= 40 and selected(list) == (last_page + 1) * page_size, "right fetches and selects the next visible page")
	check(metadata_requests.count("https://api.beatsaver.com/maps/plays/1") == 1, "pagination requests the next catalog page only once")
	await stick(JOY_AXIS_LEFT_X, 0)
	await stick(JOY_AXIS_LEFT_X, -0.9)
	check(selected(list) < 20 and root.gui_get_focus_owner() == list, "left returns to the previous visible page")
	await stick(JOY_AXIS_LEFT_X, 0)
	# Complete a queued page after the user has moved to an action: metadata may
	# append, but must not steal focus back to the list.
	panel.next_page_available = -1
	browser._online_select(floori(float(list.item_count - 1) / page_size) * page_size, true)
	panel.next_page_available = 2
	browser._online_page(1)
	panel.get_node("search").grab_focus()
	await frames(12)
	check(panel.song_data.size() == 60 and root.gui_get_focus_owner() == panel.get_node("search"), "late page keeps focus on the chosen action")
	# The same applies when the user changes selection while waiting.
	panel.next_page_available = -1
	browser._online_select(floori(float(list.item_count - 1) / page_size) * page_size, true)
	panel.next_page_available = 3
	browser._online_page(1)
	browser._online_step(-1)
	var chosen := selected(list)
	await frames(12)
	check(panel.song_data.size() == 80 and selected(list) == chosen and root.gui_get_focus_owner() == list, "late page preserves a newer list selection")
	await tap(JOY_BUTTON_B)
	check(root.gui_get_focus_owner() == panel.get_node("download"), "A moves from the list to the selected song's actions")
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == panel.get_node("search"), "right reaches Search from Download")
	await stick(JOY_AXIS_LEFT_X, 0)
	await tap(JOY_BUTTON_B)
	check(bridge.online_keyboard.visible, "A opens online search keyboard")
	var key_before := root.gui_get_focus_owner()
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() != key_before, "online keyboard owns stick navigation")
	await stick(JOY_AXIS_LEFT_X, 0)
	bridge._cancel()
	await frames()
	browser.select_tab(2)
	await frames(8)
	var p = game.settings_panel
	var scroll := p.get_node("ScrollContainer") as ScrollContainer
	check(p.get_node("defaults").text == "Y  Default" and p.get_node("apply").text == "X  Apply", "settings shortcuts are labelled")
	var expected: Array[Control] = [p.audio_master_control, p.audio_sfx_control, p.audio_music_control, p.get_node("ScrollContainer/VBox/recenter"), p.d_background, p.cut_blocks, p.glare_control, p.saber_tail_control, p.show_debug_control]
	if p.show_collisions.visible: expected.append(p.show_collisions)
	expected.append_array([p.bombs_enabled_control, p.hide_center_walls_control, p.saber_thickness, p.saber_control, p.left_saber_col, p.right_saber_col, p.ui_volume_slider, p.left_saber_posx_control, p.left_saber_posy_control, p.left_saber_posz_control, p.left_saber_rotx_control, p.left_saber_roty_control, p.left_saber_rotz_control, p.right_saber_posx_control, p.right_saber_posy_control, p.right_saber_posz_control, p.right_saber_rotx_control, p.right_saber_roty_control, p.right_saber_rotz_control, p.player_height_offset_control, p.disable_map_color_control, p.get_node("defaults"), p.get_node("apply")])
	check(root.gui_get_focus_owner() == expected[0], "settings opens at the first audio slider")
	p.d_background.set_pressed_no_signal(true)
	p.cut_blocks.set_pressed_no_signal(true)
	await frames()
	var neutral: Color = bridge.tv_style.BORDER
	check((p.d_background.get_theme_stylebox("pressed") as StyleBoxFlat).border_color.is_equal_approx(neutral), "enabled unfocused toggle has a neutral border")
	check((p.cut_blocks.get_theme_stylebox("pressed") as StyleBoxFlat).border_color.is_equal_approx(neutral), "other enabled toggle does not look focused")
	await shot("settings-top")
	var max_scroll := 0
	for i in range(1, expected.size()):
		await stick(JOY_AXIS_LEFT_Y, 0.9)
		check(root.gui_get_focus_owner() == expected[i], "down reaches setting %d: %s" % [i, expected[i].name])
		if i == 1:
			await stick(JOY_AXIS_LEFT_Y, 0.95)
			check(root.gui_get_focus_owner() == expected[i], "a short hold does not skip settings")
			await create_timer(0.55).timeout
			var repeated_index := expected.find(root.gui_get_focus_owner())
			check(repeated_index >= 2 and repeated_index <= 4, "a longer hold moves through settings at a controlled rate")
			await stick(JOY_AXIS_LEFT_Y, 0)
			var released := root.gui_get_focus_owner()
			await create_timer(0.25).timeout
			check(root.gui_get_focus_owner() == released, "settings navigation stops when the stick is released")
			expected[i].grab_focus()
			await frames()
		if scroll.is_ancestor_of(expected[i]):
			check(scroll.get_global_rect().has_point(expected[i].get_global_rect().get_center()), "focused setting is scrolled into view: %s" % expected[i].name)
		if expected[i] == p.disable_map_color_control:
			check(scroll.get_global_rect().has_point(p.spectator_hud_control.get_global_rect().get_center()), "disabled spectator options can still be read")
		if expected[i] == p.left_saber_col: await shot("settings-color-focus")
		if expected[i] == p.left_saber_posx_control:
			var focused_box := p.left_saber_posx_control.get_line_edit().get_theme_stylebox("normal") as StyleBoxFlat
			var other_box := p.left_saber_posy_control.get_line_edit().get_theme_stylebox("normal") as StyleBoxFlat
			check(focused_box.border_color.is_equal_approx(bridge.tv_style.ACCENT), "focused number has a visible focus border")
			check(not other_box.border_color.is_equal_approx(bridge.tv_style.ACCENT), "other numbers are not shown as focused")
			await shot("settings-number-focus")
		if expected[i] == p.saber_control:
			check(not p.saber_control.flat, "settings dropdown displays the focused background")
			await shot("settings-dropdown-focus")
		max_scroll = maxi(max_scroll, scroll.scroll_vertical)
		await stick(JOY_AXIS_LEFT_Y, 0)
	check(max_scroll > 0, "settings scroll follows controller focus")
	check(not expected.has(p.spectator_view_control) and not expected.has(p.spectator_hud_control), "disabled settings are skipped")
	await shot("settings-bottom")
	for i in range(expected.size() - 2, -1, -1):
		await stick(JOY_AXIS_LEFT_Y, -0.9)
		check(root.gui_get_focus_owner() == expected[i], "up reaches setting %d: %s" % [i, expected[i].name])
		await stick(JOY_AXIS_LEFT_Y, 0)
	check(scroll.scroll_vertical == 0, "settings scroll returns to the top")
	p.d_background.grab_focus()
	await frames()
	check((p.d_background.get_theme_stylebox("pressed") as StyleBoxFlat).border_color.is_equal_approx(bridge.tv_style.ACCENT), "focused toggle keeps the focus border")
	check((p.cut_blocks.get_theme_stylebox("pressed") as StyleBoxFlat).border_color.is_equal_approx(neutral), "other enabled toggle remains neutral")
	await shot("settings-toggle-focused")
	var was_enabled: bool = p.d_background.button_pressed
	await tap(JOY_BUTTON_B)
	check(p.d_background.button_pressed != was_enabled, "A toggles the focused setting")
	await tap(JOY_BUTTON_B)
	check(p.d_background.button_pressed == was_enabled, "A toggles the setting back")
	var settings = root.get_node("Settings")
	var original_events: bool = settings.events
	var default_events: bool = settings.default_values["events"]
	var saved_events := not default_events
	settings.events = saved_events
	settings.save()
	p.d_background.button_pressed = saved_events
	var saved_bytes := FileAccess.get_file_as_bytes("user://config.ini")
	await button(JOY_BUTTON_X, true)
	check(settings.events == default_events and game.gamestate == game.gamestate_settings, "Y restores default settings")
	check(FileAccess.get_file_as_bytes("user://config.ini") == saved_bytes, "Y does not save defaults before Apply")
	p.d_background.button_pressed = saved_events
	await button(JOY_BUTTON_X, true)
	check(settings.events == saved_events, "holding Y does not restore defaults repeatedly")
	await button(JOY_BUTTON_X, false)
	await tap(JOY_BUTTON_X)
	check(settings.events == default_events, "Y works again after release")
	await tap(JOY_BUTTON_A)
	check(game.gamestate == game.gamestate_mapselection and settings.events == saved_events, "B discards defaults and restores saved settings")
	browser.select_tab(2)
	await frames(8)
	p.get_node("defaults").grab_focus()
	await tap(JOY_BUTTON_B)
	check(settings.events == default_events and FileAccess.get_file_as_bytes("user://config.ini") == saved_bytes, "A on Default also leaves defaults unsaved")
	await tap(JOY_BUTTON_LEFT_SHOULDER)
	check(settings.events == saved_events and browser.current_tab() == 1, "L also cancels defaults chosen with A")
	browser.select_tab(2)
	await frames(8)
	p.d_background.button_pressed = default_events
	p.saber_control.grab_focus()
	p.saber_control.show_popup()
	await frames()
	await tap(JOY_BUTTON_Y)
	check(p.saber_control.get_popup().visible and game.gamestate == game.gamestate_settings and settings.events == default_events and FileAccess.get_file_as_bytes("user://config.ini") == saved_bytes, "dropdown owns input and X does not apply settings")
	p.saber_control.get_popup().hide()
	await frames()
	await tap(JOY_BUTTON_Y)
	check(game.gamestate == game.gamestate_mapselection and settings.events == default_events, "X applies settings and returns to songs")
	settings.reload()
	check(settings.events == default_events, "X persists settings")
	settings.events = original_events
	settings.save()
	print("MENU_NAVIGATION_RESULT " + JSON.stringify({"checks":checks,"failures":failures,"metadata_requests":metadata_requests,"network_requests":0,"hardware_verified":false}))
	for node in root.find_children("*", "", true, false):
		if node is AudioStreamPlayer or node is AudioStreamPlayer3D:
			node.stop()
			node.stream = null
	await create_timer(0.1).timeout
	game.queue_free()
	await frames()
	quit(0 if failures.is_empty() else 1)
