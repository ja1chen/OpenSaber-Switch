extends SceneTree
var game
var bridge
var score
var checks := 0
var failures: Array[String] = []
var screenshot_dir := ""

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label); push_error(label)

func frames(n: int = 2) -> void:
	for i in n: await process_frame; await physics_frame

func capture(name: String) -> void:
	if screenshot_dir.is_empty(): return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(screenshot_dir.path_join(name + ".png"))

func tap(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button; event.pressed = true
	Input.parse_input_event(event); await frames()
	event = InputEventJoypadButton.new()
	event.button_index = button; event.pressed = false
	Input.parse_input_event(event); await frames()

func check_weapons(hidden: bool, state: String) -> void:
	for saber in [game.left_saber,game.right_saber]:
		check(saber.is_visible_in_tree() != hidden,state + " whole saber visibility")
	for ray in [game.left_ui_raycast,game.right_ui_raycast]:
		check(not ray.is_visible_in_tree() and not ray.is_physics_processing(),state + " VR ray hidden and disabled")

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshot_dir = arg.trim_prefix("--screenshots=")
	call_deferred("run")

func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	while not game._startup_loading.finished: await frames(1)
	await frames(5)
	bridge = game.get_node("SwitchAdapter"); score = root.get_node("Scoreboard")
	check(bridge.layer.get_node_or_null("GameplayHUD") == null,"no duplicate 2D gameplay statistics")
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(not node.visible,"menu hides original gameplay statistics")
	var song_panel: Control = game.main_menu.ui_control
	var score_panel: Control = game.highscore_canvas.ui_control
	var song_rect := song_panel.get_global_rect()
	var home_score_rect := score_panel.get_global_rect()
	check(absf(song_rect.position.y-home_score_rect.position.y)<0.5 and absf(song_rect.end.y-home_score_rect.end.y)<0.5,"home score and song borders align top and bottom")
	var song_style: StyleBoxFlat = song_panel.get_theme_stylebox("panel")
	var score_style: StyleBoxFlat = score_panel.get_theme_stylebox("panel")
	check(absf(song_style.border_width_left*song_panel.scale.x-score_style.border_width_left*score_panel.scale.x)<0.1,"home borders have equal displayed stroke")
	check(song_style.bg_color==score_style.bg_color and song_style.border_color==score_style.border_color,"home panel colors match")
	var info = game.menu._all_songs[0]
	var highscores = root.get_node("Highscores")
	highscores.clear_table()
	highscores.add_highscore(info,info.difficulty_beatmaps[0].difficulty_rank,"Existing Player",1)
	game._on_BeepSaberMainMenu_difficulty_changed(info,info.difficulty_beatmaps[0].difficulty_rank)
	await frames()
	await capture("home")
	bridge.show_notice("Connect both Joy-Con")
	bridge.feedback_until_msec = Time.get_ticks_msec()+60000
	bridge.feedback.show()
	await game.start_map(info,info.difficulty_beatmaps[0]); await frames(8)
	check(not bridge.feedback.visible and bridge.feedback_until_msec==0,"menu warnings do not remain on screen after gameplay starts")
	score.points = 12345; score.combo = 23; score.multiplier = 3
	score.right_notes = 9; score.wrong_notes = 1
	score.score_changed.emit(); await frames()
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(node.is_visible_in_tree(),"playing shows original gameplay statistics")
	check((game.point_label.mesh as TextMesh).text.contains("12345"),"original score shows actual points")
	var multiplier_text: String = (game.multiplier_label.mesh as TextMesh).text
	check(multiplier_text.contains("Combo 23") and multiplier_text.contains("x 3"),"original label shows combo and multiplier")
	check(game.percent_indicator.label.text == "90%","original indicator shows accuracy")
	check(game.point_label.position.is_equal_approx(Vector3(1.5,1.595,-2.5)) and game.multiplier_label.position.is_equal_approx(Vector3(-1.75,1.375,-2.5)) and game.percent_indicator.position.is_equal_approx(Vector3(1.5,1,-2.5)),"original statistics retain their layout with room above the accuracy ring")
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(node.scale.is_equal_approx(Vector3.ONE*1.4),"original gameplay statistic is enlarged consistently")
	for node in [game.point_label,game.multiplier_label]:
		check(node.mesh.font_size==22 and is_equal_approx(node.mesh.pixel_size,0.005),"score and combo use adjusted text meshes")
	check(game.percent_indicator.label.font_size==36 and is_equal_approx(game.percent_indicator.label.pixel_size,0.003),"accuracy uses an adjusted text mesh")
	var score_bounds: AABB = game.point_label.get_aabb()
	var ring_bounds: AABB = game.percent_indicator.get_aabb()
	check(game.point_label.to_global(score_bounds.position).y > game.percent_indicator.to_global(ring_bounds.end).y,"enlarged score remains above the accuracy ring")
	var stats_camera: Camera3D = game.get_node("XROrigin3D/XRCamera3D")
	var score_bottom := stats_camera.unproject_position(game.point_label.to_global(Vector3(0,score_bounds.position.y,0)))
	var ring_top := stats_camera.unproject_position(game.percent_indicator.to_global(Vector3(0,ring_bounds.end.y,0)))
	check(ring_top.y-score_bottom.y >= 7.0,"score and accuracy ring have a visible gap at the default camera")
	score.right_notes = 10; score.wrong_notes = 0
	score.score_changed.emit(); await frames()
	var percent_label := game.percent_indicator.get_node("PercentLabel") as MeshInstance3D
	var percent_bounds := percent_label.get_aabb()
	check(is_equal_approx(percent_label.position.x,-0.025),"accuracy text is slightly left of the ring center")
	var text_center := stats_camera.unproject_position(percent_label.to_global(percent_bounds.get_center()))
	var ring_center := stats_camera.unproject_position(game.percent_indicator.global_position)
	check(absf(text_center.x-ring_center.x) < 5.0,"100 percent appears centered inside the ring from the default camera")
	var corner := Vector2(maxf(absf(percent_bounds.position.x+percent_label.position.x),absf(percent_bounds.end.x+percent_label.position.x)),maxf(absf(percent_bounds.position.y+percent_label.position.y),absf(percent_bounds.end.y+percent_label.position.y)))
	check(game.percent_indicator.label.text == "100%" and corner.length() < ring_bounds.size.x*sqrt(0.125),"100 percent fits inside the accuracy ring (corner %.3f, radius %.3f)" % [corner.length(),ring_bounds.size.x*sqrt(0.125)])
	await capture("playing-perfect")
	score.right_notes = 9; score.wrong_notes = 1
	score.score_changed.emit(); await frames()
	check(not bridge.feedback.visible and bridge.flash.color.a == 0.0,"gameplay has no added feedback banner or flash")
	var camera: Camera3D = game.get_node("XROrigin3D/XRCamera3D")
	var feedback_rect: Rect2 = bridge.feedback.get_global_rect()
	bridge.set_physics_process(false)
	var camera_position := camera.position
	var near_size := camera.unproject_position(Vector3(0.1,1.4,-0.8)).distance_to(camera.unproject_position(Vector3(-0.1,1.4,-0.8)))
	camera.position.z = 2.3
	await frames()
	var far_size := camera.unproject_position(Vector3(0.1,1.4,-0.8)).distance_to(camera.unproject_position(Vector3(-0.1,1.4,-0.8)))
	check(bridge.feedback.get_global_rect() == feedback_rect and feedback_rect.size == Vector2(1000,54),"2D menu notice keeps its size when camera depth changes")
	check(near_size > far_size,"world-space score text grows with the closer camera")
	camera.position = camera_position
	bridge.set_physics_process(true)
	check_weapons(false,"playing")
	await capture("playing")
	score.points_awarded.emit(Vector3(0,1.4,-0.8),"100")
	await frames(10)
	var floating_index: int = posmod(game.points_label_driver.current_point_label-1,4)
	check(game.points_label_driver.points_label[floating_index].text_mesh.text == "100" and not bridge.feedback.visible,"original floating score appears without an added banner")
	await capture("playing-original-score")
	game._transition_game_state(game.gamestate_paused)
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(node.visible,"pause immediately shows the original statistics")
	await frames()
	check_weapons(true,"paused")
	check(bridge.hint.visible,"pause shows bottom instructions")
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(node.is_visible_in_tree(),"pause retains original statistics")
	var pause_panel = game.pause_menu.ui_control
	var continue_button: Button = pause_panel.get_node("continue")
	var restart_button: Button = pause_panel.get_node("restart")
	check(root.gui_get_focus_owner() == continue_button,"pause defaults to Continue")
	check(continue_button.get_theme_stylebox("normal").bg_color == Color("58dfd0"),"focused item has shared teal background")
	check(continue_button.get_theme_color("font_color") == Color("082725"),"focused item uses dark contrasting text")
	check(restart_button.get_theme_stylebox("normal").bg_color == Color("161f2b"),"unselected item stays dark")
	await capture("paused")
	check(bridge.hint.text == "L/ZL: left center | R/ZR: right center | X: center position\nD-pad up/down: forward/back | Y: center angle (Forward)","pause guide shows recenter controls on the first line and movement and angle on the second")
	var hint_font: Font = bridge.hint.get_theme_font("font")
	var hint_size: int = bridge.hint.get_theme_font_size("font_size")
	check(hint_font.get_height(hint_size)*2 <= bridge.hint.size.y and bridge.hint.get_global_rect().end.y <= 720,"both pause instruction lines fit on screen")
	for line: String in bridge.hint.text.split("\n"):
		check(hint_font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,hint_size).x<=bridge.hint.size.x,"pause instructions fit without clipping")
	await tap(JOY_BUTTON_Y)
	check(bridge.hint.text.contains("X: center position") and bridge.recenter_direction == "forward" and root.gui_get_focus_owner()==continue_button,"position center keeps pause selection and Forward")
	for mode in ["diagonal","up","auto","down","forward"]:
		await tap(JOY_BUTTON_X)
		check(bridge.recenter_direction == mode and root.gui_get_focus_owner() == continue_button,"Y changes the angle without moving pause focus: "+mode)
		var lines: PackedStringArray = bridge.hint.text.split("\n")
		check(lines.size()==2 and lines[0].ends_with("X: center position") and lines[1].ends_with("Y: center angle ("+bridge._recenter_direction_name()+")"),"current angle remains on the second line: "+mode)
		for line: String in lines:
			check(hint_font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,hint_size).x <= bridge.hint.size.x,"pause hint line fits for angle: "+mode)
	await capture("paused-native")
	await tap(JOY_BUTTON_Y)
	var paused_depth: float = game.xr_origin.position.z
	await tap(JOY_BUTTON_DPAD_DOWN)
	check(root.gui_get_focus_owner() == restart_button and is_equal_approx(game.xr_origin.position.z,paused_depth),"down selects Restart without moving the player")
	check(restart_button.get_theme_stylebox("normal").bg_color == Color("58dfd0") and continue_button.get_theme_stylebox("normal").bg_color == Color("161f2b"),"highlight follows focus")
	await capture("paused-restart")
	await tap(JOY_BUTTON_DPAD_DOWN)
	check(root.gui_get_focus_owner() == pause_panel.get_node("mainmenu"),"down selects Main Menu")
	await tap(JOY_BUTTON_DPAD_RIGHT)
	check(root.gui_get_focus_owner() == continue_button,"right wraps to Continue in visual order")
	await tap(JOY_BUTTON_B); await frames(120)
	check(game.gamestate == game.gamestate_playing,"A activates Continue and resumes")
	check_weapons(false,"resumed")
	game._transition_game_state(game.gamestate_paused); await frames()
	check(root.gui_get_focus_owner() == continue_button,"next pause resets focus to Continue")
	game._transition_game_state(game.gamestate_playing); await frames()
	game._on_song_ended()
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(not node.visible,"result immediately hides gameplay statistics")
	await frames()
	check(game.gamestate == game.gamestate_mapcomplete,"new record goes directly to results")
	check(bridge.result_repeat.is_visible_in_tree() and root.gui_get_focus_owner()==bridge.result_repeat,"Repeat available after record save")
	var result_title: TextMesh = game.endscore.get_node("NameLabel").mesh
	check(result_title.font_size >= 32 and result_title.font.has_char("龍".unicode_at(0)), "compact result title retains full-resolution CJK font")
	check(game.endscore.get_node("Details").scale.x < 1.0 and game.endscore.get_node("PercentIndicator/PercentLabel").scale.x < 1.0, "score and percentage text use compact scale")
	check(game.endscore.get_node("GradeViewport/GradeLabel").get_theme_font_size("normal_font_size") < 160 and bridge.result_repeat.get_theme_font_size("font_size") <= 20, "grade and action fonts are reduced")
	check(not game.name_selector_canvas.ui_control.is_visible_in_tree(),"record name buttons hidden")
	check(not game.highscore_keyboard.visible and not bridge.keyboard_purpose.visible,"record keyboard and prompt hidden")
	for panel in bridge.panels:
		if game.highscore_keyboard.is_ancestor_of(panel[0]):
			check(not panel[1].is_visible_in_tree(),"flattened record input hidden")
	highscores.load_hs_table()
	var records: Array = highscores.get_records(info,info.difficulty_beatmaps[0].difficulty_rank)
	check(records[0].score == 12345 and records[0].player_name == "Switch Player","record persisted under default name")
	check(records.size() == 2 and records[1].player_name == "Existing Player","prior record preserved")
	check_weapons(true,"new record")
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(not node.visible,"result hides gameplay statistics")
	if not screenshot_dir.is_empty(): await frames(330)
	await capture("new-record")
	game._transition_game_state(game.gamestate_mapcomplete); await frames()
	check(bridge.result_repeat.is_visible_in_tree() and bridge.result_menu.is_visible_in_tree(),"result actions restored after name entry")
	check(not game.name_selector_canvas.ui_control.is_visible_in_tree(),"result hides name shortcuts")
	check_weapons(true,"result")
	await capture("result")
	game._restart_button(); await frames(8)
	check_weapons(false,"retry")
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(node.visible,"retry restores original statistics")
	game._main_menu_button()
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(not node.visible,"menu transition immediately hides original statistics")
	await frames()
	for node in [game.point_label,game.multiplier_label,game.percent_indicator]:
		check(not node.visible,"return to menu hides original statistics")
	game.menu._on_Search_Button_button_up(); await frames()
	check(game.highscore_keyboard.visible and bridge.keyboard_purpose.visible,"song search keyboard remains available")
	print("TV_LAYOUT_RESULT " + JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	bridge.request_exit()
