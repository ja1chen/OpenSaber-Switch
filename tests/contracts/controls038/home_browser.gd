extends SceneTree
var game
var bridge
var browser
var checks := 0
var failures: Array[String] = []
var screenshot_dir := ""
class FakeMotion:
	extends RefCounted
	var _motion_state = {"npads": []}
	var left := true
	var right := true
	func refresh_controller_status() -> void: pass
	func is_ready(side: String) -> bool: return left if side == "left" else right
class FixtureMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var fixture := {}
	func _read_backend_snapshot() -> Dictionary: return fixture
	func save_motion_diagnostics(_reason: String = "manual") -> Dictionary:
		return {"ok":true,"skipped":true}
func fixture_sensor(side: String, ready: bool, number: int) -> Dictionary:
	return {"id":side,"side":side,"npad_id":0,"generation":1,"style":"JoyDual",
		"connected":true,"started":ready,"fresh":ready,"valid":ready,"age_ms":0,
		"status":"LIVE" if ready else "WAITING_FOR_SAMPLE","sampling_number":number,
		"direction":Basis.IDENTITY,"gyro_native":Vector3.ZERO,"angle_native":Vector3.ZERO,
		"accel_native":Vector3.UP,"direction_raw9":PackedFloat32Array([1,0,0,0,1,0,0,0,1]),
		"private_test_marker":"DO_NOT_CAPTURE"}
func fixture_snapshot(right_ready: bool = true) -> Dictionary:
	return {"available":true,"api_version":1,
		"npads":[{"npad_id":0,"style":"JoyDual","connected":true,"left_connected":true,"right_connected":true,"private_test_marker":"DO_NOT_CAPTURE"}],
		"sensors":[fixture_sensor("left",true,10),fixture_sensor("right",right_ready,10)]}
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func visible_tracking_warning() -> bool:
	for node in bridge.layer.find_children("*", "Label", true, false):
		if node.is_visible_in_tree() and node.text.begins_with("Waiting for controller tracking"):
			return true
	return false
func frames(n: int = 3) -> void:
	for i in n: await process_frame; await physics_frame
func button(index: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new(); event.button_index = index; event.pressed = pressed
	Input.parse_input_event(event); await frames()
func tap(index: int) -> void:
	await button(index, true); await button(index, false)
func stick(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new(); event.axis = axis; event.axis_value = value
	Input.parse_input_event(event); await frames()
func selected() -> int:
	var values: PackedInt32Array = game.menu.songs_menu.get_selected_items()
	return values[0] if not values.is_empty() else -1
func shot(name: String) -> void:
	if screenshot_dir.is_empty(): return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(screenshot_dir.path_join(name + ".png"))
func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshot_dir = arg.trim_prefix("--screenshots=")
	call_deferred("run")
func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	while not game._startup_intro.finished: await frames(1)
	bridge = game.get_node("SwitchAdapter"); browser = bridge.home_browser
	check(bridge.recenter_direction == "forward" and not bridge.motion.auto_tilt_enabled, "home starts with Forward recentering")
	var menu = game.menu
	await frames()
	check(browser.tabs.size() == 3 and browser.current_tab() == 0 and browser.toolbar.visible, "songs tab visible on entry")
	check(menu.get_node("Play_Button").is_visible_in_tree() and not bridge.upload_button.visible and not menu.get_node("Exit_Button").visible, "play is visible while upload and exit remain hidden")
	check(menu.get_node("LoadPlaylists_Button").text == "Refresh" and menu.delete_button.text == "Delete" and browser.cancel_hint.text == "Cancel", "refresh and delete do not advertise shortcuts")
	var sort_rect: Rect2 = menu.playlist_selector.get_global_rect()
	var sort_key_rect: Rect2 = browser.sort_shortcut.get_global_rect()
	var songs_rect: Rect2 = menu.songs_menu.get_global_rect()
	var search_rect: Rect2 = menu.get_node("Search_Button").get_global_rect()
	check(browser.sort_shortcut.text == "-" and browser.sort_shortcut.is_visible_in_tree() and browser.sort_shortcut.get_theme_stylebox("normal") is StyleBoxEmpty, "minus shortcut has no separate border")
	check(absf(sort_rect.end.x-songs_rect.end.x)<1.0 and absf(sort_key_rect.end.x-sort_rect.position.x)<1.0 and search_rect.end.x+20.0 < sort_key_rect.position.x, "minus sits close to the right-aligned sort selector")
	var selector_font: Font = menu.playlist_selector.get_theme_font("font")
	var selector_font_size: int = menu.playlist_selector.get_theme_font_size("font_size")
	var selector_scale: float = menu.playlist_selector.get_global_transform().get_scale().x
	for i in menu.playlist_selector.item_count:
		var label_width: float = selector_font.get_string_size(menu.playlist_selector.get_item_text(i),HORIZONTAL_ALIGNMENT_LEFT,-1,selector_font_size).x*selector_scale
		check(label_width+30.0 <= sort_rect.size.x, "sorting option fits without clipping: "+menu.playlist_selector.get_item_text(i))
	for name: String in ["LoadPlaylists_Button","Play_Button","Delete_Button"]:
		var button_rect: Rect2 = menu.get_node(name).get_global_rect()
		check(songs_rect.position.x <= button_rect.position.x and button_rect.end.x <= songs_rect.end.x+1.0, "home action fits beneath the song list: "+name)
	var refresh_rect: Rect2 = menu.get_node("LoadPlaylists_Button").get_global_rect()
	var play_rect: Rect2 = menu.get_node("Play_Button").get_global_rect()
	var delete_rect: Rect2 = menu.delete_button.get_global_rect()
	check(delete_rect.position.x-refresh_rect.end.x >= 8.0 and play_rect.position.x-delete_rect.end.x >= 8.0, "home actions are ordered Refresh, Delete, Play with gaps")
	check(browser.tab_key_left.text == "L" and browser.tab_key_right.text == "R", "shoulder keys flank tabs")
	check(browser.footer.is_visible_in_tree() and browser.stick_icon.is_visible_in_tree() and browser.stick_hint.is_visible_in_tree() and browser.vertical_icon.is_visible_in_tree() and browser.horizontal_icon.is_visible_in_tree() and browser.accept_icon.is_visible_in_tree() and browser.cancel_icon.is_visible_in_tree(), "shared footer displays stick, arrow and A/B icons")
	check(browser.version_label.get_global_rect().position.x < 40 and browser.version_label.text == "OpenSaber Motion", "project name is at bottom left")
	check(browser.stick_icon.get_global_rect().position.x >= 900 and browser.cancel_hint.get_global_rect().end.x <= 1240, "controller hints stay outside the central stage")
	var has_footer_panel := false
	for child in browser.footer.get_children():
		if child is Panel: has_footer_panel = true
	check(not has_footer_panel, "footer draws directly over the stage without a background panel")
	check(browser.vertical_icon.kind == "vertical" and browser.horizontal_icon.kind == "horizontal" and browser.accept_icon.kind == "A" and browser.cancel_icon.kind == "B", "direction and A/B symbols use drawn geometry")
	for sample in [["Songs","Pages","OK","Cancel"],["Diff","Actions","OK","Cancel"],["Select","Actions","OK","Cancel"],["Select","Adjust","OK","Cancel"],["Songs","Pages","Actions","Back"],["","Navigate","OK","Cancel"]]:
		browser._set_footer_hints(sample[0],sample[1],sample[2],sample[3])
		check(browser.cancel_hint.get_global_rect().end.x <= 1240, "footer fits for " + str(sample))
		var ordered := [browser.stick_icon,browser.vertical_icon,browser.stick_hint,browser.horizontal_icon,browser.page_hint,browser.accept_icon,browser.action_hint,browser.cancel_icon,browser.cancel_hint]
		var no_overlap := true
		for i in range(1, ordered.size()):
			if ordered[i-1].get_global_rect().end.x > ordered[i].get_global_rect().position.x: no_overlap = false
		check(no_overlap, "footer symbols and labels do not overlap")
		for label in [browser.stick_hint,browser.page_hint,browser.action_hint,browser.cancel_hint]:
			var font: Font = label.get_theme_font("font")
			check(font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x <= label.size.x, "footer label is not clipped: " + label.text)
			check(label.text.to_ascii_buffer().get_string_from_ascii() == label.text, "footer label uses portable ASCII")
	var sort_start: int = menu.playlist_selector.selected
	var sort_count: int = menu.playlist_selector.item_count
	var sort_events: Array[int] = []
	menu.playlist_selector.item_selected.connect(func(index: int) -> void: sort_events.append(index))
	var sort_focus := root.gui_get_focus_owner()
	var diagnostic_before_sort: bool = bridge.diagnostic
	await button(JOY_BUTTON_BACK,true)
	var first_sort := posmod(sort_start+1,sort_count)
	check(menu.playlist_selector.selected == first_sort and sort_events == [first_sort] and root.gui_get_focus_owner() == sort_focus, "minus advances sorting without moving focus")
	await button(JOY_BUTTON_BACK,true)
	check(menu.playlist_selector.selected == first_sort and sort_events.size() == 1, "holding minus does not repeat sorting")
	await button(JOY_BUTTON_BACK,false)
	for i in range(1,sort_count): await tap(JOY_BUTTON_BACK)
	check(menu.playlist_selector.selected == sort_start and sort_events.size() == sort_count and bridge.diagnostic == diagnostic_before_sort, "minus cycles through all sorting choices and wraps on Songs")
	var fake := FakeMotion.new()
	fake._motion_state.npads = [{"style":"Handheld","connected":true}]
	check(not bridge._can_start_motion(fake) and bridge.feedback.visible and bridge.feedback.z_index > 100 and bridge.feedback.text.contains("Detach"), "handheld blocks start and shows unobscured warning")
	check(bridge.feedback_until_msec - Time.get_ticks_msec() > 3000, "start warning remains readable")
	await shot("warning")
	fake._motion_state.npads = [{"style":"JoyDual","connected":true,"left_connected":true,"right_connected":true}]
	fake.right = false
	check(bridge._can_start_motion(fake), "connected detached pair can start while tracking is pending")
	fake.right = true
	check(bridge._can_start_motion(fake), "detached dual ready permits start")
	var fixture := FixtureMotion.new()
	fixture.fixture = fixture_snapshot()
	root.add_child(fixture); await frames()
	check(fixture.is_ready("left") and fixture.is_ready("right"), "real adapter maps two live detached hands")
	var left_neutral: int = fixture.side_status("left").neutral_revision
	var right_neutral: int = fixture.side_status("right").neutral_revision
	check(bridge._can_start_motion(fixture), "live fixture passes the real start guard")
	check(fixture.side_status("left").neutral_revision == left_neutral and fixture.side_status("right").neutral_revision == right_neutral, "checking start does not recenter either hand")
	fixture.fixture = fixture_snapshot(false)
	check(bridge._can_start_motion(fixture) and fixture.is_ready("left") and not fixture.is_ready("right"), "connected pair starts even if one actual adapter stream is waiting")
	var original_motion = bridge.motion
	var original_state = game.gamestate
	var original_previous_state = bridge.previous_state
	bridge.motion = fixture; game.gamestate = game.gamestate_playing; bridge.previous_state = game.gamestate_playing
	bridge._process(0.016)
	bridge._physics_process(0.016)
	check(not visible_tracking_warning(), "gameplay does not display a tracking warning for an unready hand")
	check(not bridge.feedback.visible and bridge.feedback_until_msec==0, "a menu connection warning does not linger into gameplay")
	check(not game.right_controller.get_meta("switch_pose_valid",true), "an untracked hand cannot produce a valid cut")
	bridge.motion = original_motion; game.gamestate = original_state; bridge.previous_state = original_previous_state
	var start_diagnostic := FileAccess.get_file_as_string("user://OpenSaber/Diagnostics/start-latest.json")
	var start_record: Variant = JSON.parse_string(start_diagnostic)
	check(start_record is Dictionary and start_record.outcome == "tracking_pending" and start_record.hands.right.stream_status == "WAITING_FOR_SAMPLE", "degraded start records the actual tracking state")
	check(not start_diagnostic.contains("DO_NOT_CAPTURE") and not start_diagnostic.contains("gyro_native") and not start_diagnostic.contains("angle_native"), "start diagnostic excludes samples and unrelated fields")
	fixture.fixture = fixture_snapshot()
	fixture.fixture.sensors[1].sampling_number = 11
	fixture.refresh_controller_status()
	check(fixture.is_ready("right") and fixture.side_status("right").neutral_revision > right_neutral, "waiting hand automatically recovers on a real valid sample")
	fixture.fixture = fixture_snapshot(false)
	fixture.fixture.npads[0].right_connected = false
	bridge._start_retry_reason = ""; bridge._start_retry_until_msec = 0; bridge._start_override_until_msec = 0
	check(not bridge._can_start_motion(fixture) and bridge.feedback.text.contains("A again"), "a physically missing hand first shows a retry warning")
	await shot("retry-warning")
	check(bridge._can_start_motion(fixture) and bridge._can_start_motion(fixture), "explicit retry permits the subsequent song-start checks")
	fixture.fixture.npads = [{"style":"Handheld","connected":true}]
	check(not bridge._can_start_motion(fixture), "a retry never overrides the attached Handheld guard")
	fixture.fixture = {"available":true,"api_version":1,"npads":[{"style":"JoyLeft","connected":true},{"style":"JoyRight","connected":true}],"sensors":[]}
	check(bridge._can_start_motion(fixture), "separate connected Joy-Con pads also start while sensors initialize")
	fixture.queue_free()
	bridge.feedback_until_msec = 0; await frames()
	await shot("songs")
	var original = menu._all_songs.duplicate()
	var source = original[0]
	var metadata: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(source.filepath + "Info.dat"))
	var songs = original.duplicate(); songs.clear()
	for i in 37:
		var info = load("res://game/BeatmapInfo/MapInfo.gd").new_v2(metadata, source.filepath)
		info.song_name = "Controller fixture %02d" % (i + 1); songs.append(info)
	menu._set_cur_playlist(songs); await frames(30)
	await tap(JOY_BUTTON_Y); await tap(JOY_BUTTON_X)
	check(menu.songs_menu.item_count == songs.size() and menu.delete_button.text == "Delete", "X and Y do not refresh or delete songs")
	menu.get_node("LoadPlaylists_Button").grab_focus(); await tap(JOY_BUTTON_B)
	check(menu.songs_menu.item_count == original.size(), "A on Refresh reloads the library")
	menu._set_cur_playlist(songs); menu.songs_menu.grab_focus(); await frames(30)
	var step: int = browser.page_size()
	check(step >= 5 and step <= 12 and selected() == 0, "bounded page size and initial selection")
	await stick(JOY_AXIS_LEFT_Y, 0.3); check(selected() == 0, "small stick deflection ignored")
	await stick(JOY_AXIS_LEFT_Y, 0.9); check(selected() == 1 and menu.current_selected == 1, "left stick selects next song")
	check(menu.get_node("SongInfo_Label").text.contains(songs[1].song_name), "song selection updates details")
	await stick(JOY_AXIS_LEFT_Y, 0.95); check(selected() == 1, "held stick does not repeat")
	await stick(JOY_AXIS_LEFT_Y, 0); await stick(JOY_AXIS_LEFT_Y, -0.9); check(selected() == 0, "left stick selects previous song")
	await stick(JOY_AXIS_LEFT_Y, 0); await stick(JOY_AXIS_LEFT_X, 0.9); check(selected() == step, "left stick right pages")
	await stick(JOY_AXIS_LEFT_X, 0.95); check(selected() == step, "held stick does not repeat pages")
	await stick(JOY_AXIS_LEFT_X, 0); await tap(JOY_BUTTON_DPAD_LEFT); check(selected() == 0, "D-pad left pages")
	await tap(JOY_BUTTON_DPAD_RIGHT); check(selected() == step, "D-pad right pages")
	await tap(JOY_BUTTON_B); check(root.gui_get_focus_owner() == menu.diff_menu, "A focuses difficulty")
	await stick(JOY_AXIS_LEFT_Y, 0.9)
	check(menu.diff_menu.get_selected_items()[0] == 1, "left stick changes difficulty")
	await stick(JOY_AXIS_LEFT_Y, 0); await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == menu.get_node("Search_Button"), "left stick reaches song actions from difficulty")
	await stick(JOY_AXIS_LEFT_X, 0)
	await stick(JOY_AXIS_LEFT_X, 0.9); check(root.gui_get_focus_owner() == menu.playlist_selector, "left stick reaches sorting")
	await stick(JOY_AXIS_LEFT_X, 0); await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == menu.get_node("LoadPlaylists_Button"), "left stick reaches refresh")
	await stick(JOY_AXIS_LEFT_X, 0); await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == menu.get_node("Play_Button"), "left stick reaches Play")
	await stick(JOY_AXIS_LEFT_X, 0); await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == menu.songs_menu, "left stick skips disabled delete and returns to songs")
	await stick(JOY_AXIS_LEFT_X, 0); menu.get_node("Search_Button").grab_focus(); await frames()
	await tap(JOY_BUTTON_B); check(game.highscore_keyboard.visible, "A opens focused search")
	var keyboard_focus := root.gui_get_focus_owner()
	var keyboard_sort: int = menu.playlist_selector.selected
	await tap(JOY_BUTTON_BACK)
	check(menu.playlist_selector.selected == keyboard_sort and bridge.diagnostic == diagnostic_before_sort, "minus does not switch sorting or diagnostics while the keyboard is open")
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() != keyboard_focus, "left stick navigates the search keyboard")
	await stick(JOY_AXIS_LEFT_X, 0)
	await button(JOY_BUTTON_RIGHT_SHOULDER, true); check(browser.current_tab() == 0, "tab switch blocked in keyboard")
	check(not bridge.feedback.visible, "shoulder during keyboard does not recenter or show tracking warning")
	await button(JOY_BUTTON_RIGHT_SHOULDER, false); bridge._cancel(); await frames()
	await button(JOY_BUTTON_RIGHT_SHOULDER, true); check(browser.current_tab() == 1, "R opens online tab")
	await button(JOY_BUTTON_RIGHT_SHOULDER, true); check(browser.current_tab() == 1, "held R does not skip a tab")
	await button(JOY_BUTTON_RIGHT_SHOULDER, false); await frames()
	check(browser.toolbar.visible and browser._tab_style_index == 1 and browser.tabs[1].is_visible_in_tree() and browser.footer.is_visible_in_tree(), "online page displays active top tab and shared footer")
	await shot("online")
	# Exercise the actual catalog without a network request or third-party songs.
	bridge.catalog_panel._is_first_show = false
	bridge.source_canvas.ui_control._on_BeatSaverButton_pressed(); await frames()
	check(bridge.catalog_canvas.visible and browser.toolbar.visible and browser.footer.visible and browser._tab_style_index == 1, "BeatSaver catalog retains online tab and footer")
	await shot("catalog")
	bridge.catalog_panel.item_list.add_item("Offline fixture one")
	bridge.catalog_panel.item_list.add_item("Offline fixture two")
	bridge.catalog_panel.item_list.select(0)
	bridge.catalog_panel.item_list.grab_focus(); await frames()
	await stick(JOY_AXIS_LEFT_Y, 0.9)
	check(bridge.catalog_panel.item_list.get_selected_items()[0] == 1, "left stick selects an online list item")
	await stick(JOY_AXIS_LEFT_Y, 0)
	bridge.catalog_panel._on_search_button_up(); await frames()
	var online_key_focus := root.gui_get_focus_owner()
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(bridge.online_keyboard.visible and root.gui_get_focus_owner() != online_key_focus, "left stick navigates the online search keyboard")
	await stick(JOY_AXIS_LEFT_X, 0); bridge._cancel(); await frames()
	bridge.catalog_panel.item_list.grab_focus(); await frames()
	var catalog_focus := root.gui_get_focus_owner()
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == catalog_focus, "online list keeps focus while paging")
	await stick(JOY_AXIS_LEFT_X, 0)
	await tap(JOY_BUTTON_B)
	check(root.gui_get_focus_owner() == bridge.catalog_panel.get_node("search"), "A reaches online actions when no valid song is selected")
	await tap(JOY_BUTTON_A)
	check(not bridge.catalog_canvas.visible and browser.current_tab() == 1, "B returns from catalog to sources")
	await tap(JOY_BUTTON_A); check(browser.current_tab() == 0 and root.gui_get_focus_owner() == menu.songs_menu, "B returns from online to song focus")
	await tap(JOY_BUTTON_RIGHT_SHOULDER); check(browser.current_tab() == 1, "R reopens online tab")
	await tap(JOY_BUTTON_RIGHT_SHOULDER); check(browser.current_tab() == 2 and game.gamestate == game.gamestate_settings, "R opens settings tab")
	await frames()
	check(browser.toolbar.visible and browser._tab_style_index == 2 and browser.tabs[2].is_visible_in_tree() and browser.footer.visible, "settings page displays active top tab and shared footer")
	check(browser.settings_note.text == "Apply saves | L/R cancels" and browser.settings_note.get_theme_font("font").get_string_size(browser.settings_note.text, HORIZONTAL_ALIGNMENT_LEFT, -1, browser.settings_note.get_theme_font_size("font_size")).x <= browser.settings_note.size.x, "ASCII settings guidance is readable")
	await shot("settings")
	var slider: HSlider = game.settings_panel.audio_master_control
	slider.value = 0.5; slider.grab_focus(); await frames()
	var slider_before: float = slider.value
	await stick(JOY_AXIS_LEFT_X, -0.9)
	check(slider.value < slider_before, "left stick adjusts a focused settings slider")
	await stick(JOY_AXIS_LEFT_X, 0)
	var position_control: SpinBox = game.settings_panel.left_saber_posx_control
	position_control.value = 0.0; position_control.grab_focus(); await frames(12)
	var position_before: float = position_control.value
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(position_control.value > position_before, "left stick adjusts a focused settings number")
	await create_timer(0.7).timeout
	check(position_control.value > position_before + position_control.step, "holding the stick repeats number adjustment")
	await stick(JOY_AXIS_LEFT_X, 0)
	var released_value: float = position_control.value
	await create_timer(0.25).timeout
	check(is_equal_approx(position_control.value, released_value), "number adjustment stops after stick release")
	await stick(JOY_AXIS_LEFT_Y, -0.9)
	check(root.gui_get_focus_owner() != position_control, "left stick can navigate away from a number setting")
	await stick(JOY_AXIS_LEFT_Y, 0)
	var saber_picker: OptionButton = game.settings_panel.saber_control
	saber_picker.grab_focus(); await frames(12); saber_picker.show_popup(); await frames()
	var saber_before: int = saber_picker.selected
	await stick(JOY_AXIS_LEFT_Y, 0.9); await stick(JOY_AXIS_LEFT_Y, 0); await tap(JOY_BUTTON_B); await frames()
	check(not saber_picker.get_popup().visible and saber_picker.selected != saber_before, "left stick selects a settings dropdown entry")
	var settings = root.get_node("Settings")
	var saved_bombs: bool = settings.bombs_enabled
	game.settings_panel.bombs_enabled_control.button_pressed = not saved_bombs
	check(settings.bombs_enabled != saved_bombs, "settings edit is pending")
	await tap(JOY_BUTTON_LEFT_SHOULDER); check(browser.current_tab() == 1, "L returns to online tab")
	check(settings.bombs_enabled == saved_bombs and game.settings_panel.bombs_enabled_control.button_pressed == saved_bombs, "switching tabs discards unapplied settings")
	await tap(JOY_BUTTON_LEFT_SHOULDER); check(browser.current_tab() == 0, "L returns to songs tab")
	await tap(JOY_BUTTON_LEFT_SHOULDER); check(browser.current_tab() == 0, "tabs clamp at first tab")
	menu._set_cur_playlist(songs); await frames(30)
	menu.playlist_selector.grab_focus(); menu.playlist_selector.show_popup(); await frames()
	var previous_sort: int = menu.playlist_selector.selected
	await stick(JOY_AXIS_LEFT_Y, 0.9); await stick(JOY_AXIS_LEFT_Y, 0); await tap(JOY_BUTTON_B); await frames()
	check(not menu.playlist_selector.get_popup().visible and menu.playlist_selector.selected != previous_sort, "left stick selects a sort popup entry")
	menu._set_cur_playlist(songs); await frames(30)
	menu.playlist_selector.grab_focus(); menu.playlist_selector.show_popup(); await frames(); var before := selected()
	var popup_focus := root.gui_get_focus_owner()
	var popup_sort: int = menu.playlist_selector.selected
	await tap(JOY_BUTTON_BACK)
	check(menu.playlist_selector.selected == popup_sort and menu.playlist_selector.get_popup().visible and bridge.diagnostic == diagnostic_before_sort, "sort popup keeps ownership of minus")
	await stick(JOY_AXIS_LEFT_X, 0.9); check(selected() == before and root.gui_get_focus_owner() == popup_focus, "sort popup owns input and underlying focus")
	menu.playlist_selector.get_popup().hide(); menu.songs_menu.grab_focus(); await frames(); await stick(JOY_AXIS_LEFT_X, 0.95)
	check(selected() == before, "held stick after popup does not page")
	await stick(JOY_AXIS_LEFT_X, 0); await stick(JOY_AXIS_LEFT_X, 0.9); check(selected() > before, "stick rearms after centering")
	await stick(JOY_AXIS_LEFT_X, 0)
	menu.delete_button.text = "Sure?"; var confirm_selection := selected()
	var confirm_sort: int = menu.playlist_selector.selected
	await tap(JOY_BUTTON_RIGHT_SHOULDER); await stick(JOY_AXIS_LEFT_Y, 0.9); await tap(JOY_BUTTON_Y); await tap(JOY_BUTTON_BACK)
	check(browser.current_tab() == 0 and selected() == confirm_selection and menu.playlist_selector.selected == confirm_sort and game.gamestate == game.gamestate_mapselection, "delete confirmation keeps its existing input ownership")
	bridge._cancel(); await stick(JOY_AXIS_LEFT_Y, 0)
	var constants = root.get_node("Constants")
	var fixture_path: String = constants.APPDATA_PATH + "Songs/controller-delete-fixture/"
	DirAccess.make_dir_recursive_absolute(fixture_path)
	var fixture_file := FileAccess.open(fixture_path + "Info.dat", FileAccess.WRITE)
	fixture_file.store_string(JSON.stringify(metadata)); fixture_file.close()
	var local = original.duplicate(); local.clear()
	local.append(load("res://game/BeatmapInfo/MapInfo.gd").new_v2(metadata, fixture_path))
	menu._set_cur_playlist(local); await frames(15)
	check(not menu.delete_button.disabled, "local fixture may be deleted")
	menu.get_node("LoadPlaylists_Button").grab_focus(); await frames()
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == menu.delete_button, "left stick reaches delete after refresh")
	await stick(JOY_AXIS_LEFT_X, 0); await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() == menu.get_node("Play_Button"), "left stick reaches Play after delete")
	await stick(JOY_AXIS_LEFT_X, 0); await stick(JOY_AXIS_LEFT_X, -0.9)
	check(root.gui_get_focus_owner() == menu.delete_button, "left stick returns to enabled delete")
	await stick(JOY_AXIS_LEFT_X, 0)
	await tap(JOY_BUTTON_X); await tap(JOY_BUTTON_Y)
	check(menu.delete_button.text == "Delete" and FileAccess.file_exists(fixture_path + "Info.dat"), "X and Y do not activate focused Delete")
	await tap(JOY_BUTTON_B); check(menu.delete_button.text == "Sure?" and FileAccess.file_exists(fixture_path + "Info.dat"), "A asks to confirm deletion")
	await tap(JOY_BUTTON_X)
	check(menu.delete_button.text == "Sure?" and FileAccess.file_exists(fixture_path + "Info.dat"), "Y does not confirm deletion")
	await tap(JOY_BUTTON_A); check(menu.delete_button.text != "Sure?" and FileAccess.file_exists(fixture_path + "Info.dat"), "B cancels delete")
	await tap(JOY_BUTTON_B); await tap(JOY_BUTTON_B)
	check(not FileAccess.file_exists(fixture_path + "Info.dat"), "second A confirms deletion")
	var empty = original.duplicate(); empty.clear(); menu._set_cur_playlist(empty); await frames()
	await stick(JOY_AXIS_LEFT_Y, 0.9); await stick(JOY_AXIS_LEFT_Y, 0)
	check(menu.songs_menu.item_count == 0 and game.gamestate == game.gamestate_mapselection, "empty list is safe")
	menu._set_cur_playlist(original); await frames(30)
	menu.get_node("Play_Button").grab_focus(); await frames(); await tap(JOY_BUTTON_B); await frames()
	check(game.gamestate == game.gamestate_playing, "A on Play starts the selected song")
	game._main_menu_button(); await frames(10)
	check(menu.get_node("Play_Button").is_visible_in_tree(), "Play is still available after returning to Songs")
	menu.songs_menu.grab_focus(); await tap(JOY_BUTTON_B)
	check(root.gui_get_focus_owner() == menu.diff_menu, "A selects difficulty")
	await stick(JOY_AXIS_LEFT_Y,0.9); await stick(JOY_AXIS_LEFT_Y,0)
	check(menu.diff_menu.get_selected_items()[0] == 1, "a non-default difficulty can be chosen before Play")
	var chosen_difficulty = menu._currently_selected_songlist_ref[menu.current_selected].difficulty_beatmaps[1]
	await button(JOY_BUTTON_B,true)
	check(root.gui_get_focus_owner() == menu.get_node("Play_Button") and game.gamestate == game.gamestate_mapselection, "confirming difficulty focuses Play without starting")
	var play_style: StyleBoxFlat = menu.get_node("Play_Button").get_theme_stylebox("normal")
	check(play_style.bg_color == Color("58dfd0"), "focused Play uses the active highlight")
	await button(JOY_BUTTON_B,false)
	check(root.gui_get_focus_owner() == menu.get_node("Play_Button") and game.gamestate == game.gamestate_mapselection, "releasing A after focus change does not start the song")
	await shot("play-focused")
	await tap(JOY_BUTTON_B); await frames()
	check(game.gamestate == game.gamestate_playing and load("res://game/Map.gd").current_difficulty == chosen_difficulty, "A on focused Play starts the chosen difficulty")
	check(bridge.recenter_direction == "forward" and bridge.control_mode == "dynamic", "home controls preserve gameplay control modes")
	var playing_sort: int = menu.playlist_selector.selected
	var playing_diagnostic: bool = bridge.diagnostic
	await tap(JOY_BUTTON_BACK)
	check(bridge.diagnostic != playing_diagnostic and menu.playlist_selector.selected == playing_sort, "minus retains diagnostics in gameplay and does not change sorting")
	var playing_selection := selected(); await stick(JOY_AXIS_LEFT_X, 0.9)
	check(selected() == playing_selection, "gameplay stick does not page songs")
	await stick(JOY_AXIS_LEFT_X, 0)
	game._transition_game_state(game.gamestate_paused); await frames()
	var paused_focus := root.gui_get_focus_owner()
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() != paused_focus, "left stick navigates pause actions")
	await stick(JOY_AXIS_LEFT_X, 0)
	game._transition_game_state(game.gamestate_playing); game._on_song_ended(); await frames()
	var result_focus := root.gui_get_focus_owner()
	await stick(JOY_AXIS_LEFT_X, 0.9)
	check(root.gui_get_focus_owner() != result_focus, "left stick navigates result actions")
	await stick(JOY_AXIS_LEFT_X, 0)
	print("HOME_BROWSER_RESULT ", JSON.stringify({"checks":checks,"failures":failures,"page_size":step,"hardware_verified":false}))
	bridge.request_exit()
