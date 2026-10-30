extends SceneTree
var game
var bridge
var scoreboard
var failures: Array[String] = []
var results: Array = []
func _initialize() -> void:
	Engine.max_fps = 120
	call_deferred("run")
func check(value: bool, label: String) -> void:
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
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame
func run() -> void:
	scoreboard = root.get_node("Scoreboard")
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.5).timeout
	bridge = game.get_node("SwitchAdapter")
	check(bridge.initialized,"bridge initialized")
	check(game.menu._all_songs.size()==3,"three original authored songs")
	await press(JOY_BUTTON_A) # Nintendo B, cancel must not quit.
	check(game.gamestate==game.gamestate_mapselection,"B on menu stays in game")
	var left_result = bridge.motion.request_recenter("left")
	check(not left_result.get("blocked",{}).has("right"),"left recenter does not operate right")
	var right_result = bridge.motion.request_recenter("right")
	check(not right_result.get("blocked",{}).has("left"),"right recenter does not operate left")
	await press(JOY_BUTTON_B)
	check(root.gui_get_focus_owner()==game.menu.diff_menu,"A song confirms difficulty focus")
	await press(JOY_BUTTON_B)
	check(root.gui_get_focus_owner()==game.menu.get_node("Play_Button"),"A difficulty confirms Play focus")
	await press(JOY_BUTTON_B)
	check(game.gamestate==game.gamestate_playing,"A Play starts original game")
	await create_timer(0.3).timeout
	await press(JOY_BUTTON_A)
	check(game.gamestate==game.gamestate_paused,"B pauses game")
	var paused_position = game.song_player.get_playback_position()
	await create_timer(0.3).timeout
	check(abs(game.song_player.get_playback_position()-paused_position)<0.025,"pause freezes stream without stop/restart")
	await press(JOY_BUTTON_A)
	await create_timer(1.7).timeout
	check(game.gamestate==game.gamestate_playing,"B resumes via original countdown")
	game._main_menu_button()
	await process_frame
	check(not game.song_player.playing,"return to menu stops song")
	for info in game.menu._all_songs:
		for difficulty in info.difficulty_beatmaps:
			game.start_map(info,difficulty)
			await process_frame
			var beginning = Time.get_ticks_msec()
			var timeout = game.song_player.stream.get_length()*2.0+15.0
			var last_report = beginning
			var cuts = 0
			var wrong = 0
			var previous_right = scoreboard.right_notes
			while game.gamestate==game.gamestate_playing and (Time.get_ticks_msec()-beginning)/1000.0<timeout:
				for cube in game.track.get_children():
					if cube.get_script() == load("res://game/BeepCube/BeepCube.gd") and cube.mi.visible and cube.position.z>=-0.02:
						var saber_type = cube.which_saber
						cuts += 1
						if cuts%5==0:
							saber_type = 1-saber_type
							wrong += 1
						var controller = game.left_controller if saber_type==0 else game.right_controller
						cube.cut(saber_type,-cube.global_basis.y*3.0,Plane(Vector3.RIGHT,cube.global_position.x),controller)
						check(not cube.mi.visible,"whole cube hidden after cut")
						check(cube.piece_left.visible and cube.piece_right.visible,"original sliced halves visible")
				if Time.get_ticks_msec()-last_report>10000:
					last_report = Time.get_ticks_msec()
					print("FLOW_PROGRESS ", info.song_name," ",difficulty.difficulty," wall=",(last_report-beginning)/1000.0," audio=",game.song_player.get_playback_position()," cuts=",cuts)
				await process_frame
			check(game.gamestate==game.gamestate_mapcomplete or game.gamestate==game.gamestate_newhighscore,"natural finish "+info.song_name+" "+difficulty.difficulty)
			var expected_data = JSON.parse_string(FileAccess.get_file_as_string(info.filepath+difficulty.beatmap_filename))
			check(cuts==expected_data._notes.size(),"all authored notes spawned "+info.song_name)
			check(scoreboard.right_notes==cuts-wrong,"same-color cuts counted "+info.song_name)
			results.append({"song":info.song_name,"difficulty":difficulty.difficulty,"cuts":cuts,"wrong_color":wrong,"right":scoreboard.right_notes,"wall_seconds":(Time.get_ticks_msec()-beginning)/1000.0,"final_state":"complete" if game.gamestate!=game.gamestate_playing else "TIMEOUT"})
			if game.gamestate==game.gamestate_newhighscore:
				await press(JOY_BUTTON_A)
				check(game.gamestate==game.gamestate_mapcomplete,"B skips record without quitting")
			await press(JOY_BUTTON_B)
			check(game.gamestate==game.gamestate_playing,"A on result retries")
			await press(JOY_BUTTON_A)
			game._main_menu_button()
			await process_frame
	var output = {"test":"original upstream continuous flow","hardware_motion_test":false,"synthetic_scoring_calls":true,"results":results,"failures":failures}
	var file := FileAccess.open("user://full_flow.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(output,"\t"))
	file.close()
	print("FULL_FLOW_RESULT ",JSON.stringify(output))
	bridge.request_exit()
