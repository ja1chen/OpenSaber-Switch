extends SceneTree
var game
var bridge
var failures: Array[String] = []
var checks := 0
func _initialize() -> void:
	Engine.max_fps = 120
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
func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.2).timeout
	bridge = game.get_node("SwitchAdapter")
	var keyboard = game.highscore_keyboard
	game.menu._on_Search_Button_button_up()
	await process_frame
	check(keyboard.visible,"search keyboard stays visible with key focus")
	check(root.gui_get_focus_owner() == keyboard._keyboard._all_letter_buttons[0],"search focuses Q key")
	await press(JOY_BUTTON_B)
	await process_frame
	check(keyboard._text_edit.text.to_lower() == "q","Nintendo A on original Q inserts one letter")
	keyboard._keyboard._backspace_button.grab_focus()
	await press(JOY_BUTTON_B)
	check(keyboard._text_edit.text == "","virtual backspace edits target without TextEdit focus")
	await press(JOY_BUTTON_A)
	check(not keyboard.visible and game.menu.songs_menu.item_count == 3,"B cancels search and restores songs")
	var settings = root.get_node("Settings")
	var original_thickness = settings.thickness
	game._settings_button()
	await process_frame
	check(root.is_embedding_subwindows(),"single-window Switch UI embeds original popups")
	var found_popup := false
	for control in game.settings_panel.find_children("*","Control",true,false):
		if control is OptionButton or control is ColorPickerButton:
			var popup: Window = control.get_popup()
			popup.popup_centered(Vector2i(400,350))
			await process_frame
			check(popup.visible,"original setting popup opens")
			await press(JOY_BUTTON_A)
			check(not popup.visible and game.gamestate==game.gamestate_settings,"B dismisses popup before canceling settings")
			found_popup = true
			break
	check(found_popup,"popup cancellation check exercised an original control")
	settings.thickness = original_thickness + 0.1
	await press(JOY_BUTTON_A)
	check(is_equal_approx(settings.thickness,original_thickness),"B cancels unsaved original settings")
	var map = load("res://game/Map.gd")
	for repetition in 100:
		var info = game.menu._all_songs[repetition%3]
		var diff = info.difficulty_beatmaps[repetition%2]
		var data = JSON.parse_string(FileAccess.get_file_as_string(info.filepath+diff.beatmap_filename))
		check(map.load_beatmap(info,diff,data),"map reload succeeds %d" % repetition)
		check(map.note_stack.size() == data._notes.size(),"threaded map reload has every note %d" % repetition)
	var info = game.menu._all_songs[0]
	game.start_map(info,info.difficulty_beatmaps[0])
	await create_timer(3.3).timeout
	var scoreboard = root.get_node("Scoreboard")
	print("CUT_GUARD_CONTEXT state=",game.gamestate==game.gamestate_playing," audio=",game.song_player.get_playback_position()," synced=",game._audio_synced_after_restart," stack=",map.note_stack.size()," track=",game.track.get_child_count())
	var found_cube := false
	for cube in game.track.get_children():
		if cube.has_method("make_chain_head") and cube.mi.visible:
			found_cube = true
			var saber = game.left_saber if cube.which_saber == 0 else game.right_saber
			var hand = game.left_controller if cube.which_saber == 0 else game.right_controller
			cube.position = Vector3(hand.position.x,1.4,0.0)
			saber.last_dt = 1.0/60.0
			saber.saber_end = cube.global_position
			saber.saber_end_past = saber.saber_end
			hand.set_meta("switch_pose_valid",true)
			hand.set_meta("switch_input_motion",true) # Explicit synthetic input for this direct callback fixture.
			var before = scoreboard.points
			var area = cube.get_node("BeepCube_Big")
			check(area != null,"test finds original cut collider")
			if area == null: break
			saber._handle_area_collided(area)
			check(scoreboard.points == before and cube.mi.visible,"static contact does not score or disappear")
			hand.set_meta("switch_pose_valid",false)
			saber.saber_end_past += Vector3(0,0.3,0)
			saber._handle_area_collided(area)
			check(scoreboard.points == before and cube.mi.visible,"invalid pose cannot cut during reconnection")
			hand.set_meta("switch_pose_valid",true)
			hand.set_meta("switch_input_motion",false)
			saber._handle_area_collided(area)
			check(scoreboard.points == before and cube.mi.visible,"synthetic positional movement without input motion cannot cut")
			hand.set_meta("switch_input_motion",true)
			saber._handle_area_collided(area)
			check(scoreboard.points > before and not cube.mi.visible,"valid moving synthetic cut uses original scoring and slices")
			before = scoreboard.points
			saber._handle_area_collided(area)
			check(scoreboard.points == before,"same hidden cube cannot score twice")
			break
	check(found_cube,"moving-cut checks exercised an actual spawned note")
	game._on_song_ended()
	await create_timer(0.1).timeout
	check(game.gamestate == game.gamestate_newhighscore,"positive first run enters original new record state")
	check(keyboard.visible,"record keyboard no longer hidden by menu focus-exited handler")
	check(keyboard._text_edit.text == "Switch Player","record default name retained")
	check(game.menu.songs_menu.item_count == 3,"record typing does not filter main song list")
	check(root.gui_get_focus_owner() == keyboard._keyboard._enter_button,"record defaults to original Enter key")
	await press(JOY_BUTTON_B)
	check(game.gamestate == game.gamestate_mapcomplete,"A confirms name and saves original highscore")
	await press(JOY_BUTTON_A)
	check(game.gamestate == game.gamestate_mapselection,"B result returns to songs")
	var result = {"test":"original UI, reload and cut guards","checks":checks,"failures":failures,"motion_is_synthetic":true}
	print("CONTROL_RESULT "+JSON.stringify(result))
	FileAccess.open("user://controls_and_reload.json",FileAccess.WRITE).store_string(JSON.stringify(result,"  "))
	bridge.request_exit()
