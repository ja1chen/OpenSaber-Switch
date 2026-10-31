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
	while not game._startup_intro.finished: await frames(1)
	await frames(5)
	bridge = game.get_node("SwitchAdapter"); score = root.get_node("Scoreboard")
	check(not bridge.gameplay_hud.visible,"menu hides gameplay statistics")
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
	await game.start_map(info,info.difficulty_beatmaps[0]); await frames(8)
	score.points = 12345; score.combo = 23; score.multiplier = 3
	score.right_notes = 9; score.wrong_notes = 1
	score.score_changed.emit(); await frames()
	check(bridge.gameplay_hud.visible,"playing HUD visible")
	check(bridge.hud_score.text.contains("12345"),"HUD uses actual score")
	check(bridge.hud_combo.text.contains("Combo 23") and bridge.hud_combo.text.contains("x 3"),"HUD uses actual combo and multiplier")
	check(bridge.hud_accuracy.text == "Hit rate\n90%","HUD mirrors original percentage")
	check(not game.point_label.visible and not game.multiplier_label.visible and not game.percent_indicator.visible,"VR statistics hidden")
	var safe_lane := Rect2(340,160,600,400)
	for label in [bridge.hud_score,bridge.hud_combo,bridge.hud_accuracy]:
		check(not label.get_global_rect().intersects(safe_lane),"HUD outside central lane")
	var score_rect: Rect2 = bridge.hud_score.get_global_rect()
	game.get_node("XROrigin3D/XRCamera3D").position += Vector3(0.5,-0.4,0)
	await frames()
	check(bridge.hud_score.get_global_rect() == score_rect,"HUD stays fixed during camera movement")
	check_weapons(false,"playing")
	await capture("playing")
	game._transition_game_state(game.gamestate_paused); await frames()
	check_weapons(true,"paused")
	check(bridge.gameplay_hud.visible and bridge.hint.visible,"pause retains statistics and bottom instructions")
	var pause_panel = game.pause_menu.ui_control
	var continue_button: Button = pause_panel.get_node("continue")
	var restart_button: Button = pause_panel.get_node("restart")
	check(root.gui_get_focus_owner() == continue_button,"pause defaults to Continue")
	check(continue_button.get_theme_stylebox("normal").bg_color == Color("58dfd0"),"focused item has shared teal background")
	check(continue_button.get_theme_color("font_color") == Color("082725"),"focused item uses dark contrasting text")
	check(restart_button.get_theme_stylebox("normal").bg_color == Color("161f2b"),"unselected item stays dark")
	await capture("paused")
	check(bridge.hint.text == "D-pad up/down: forward/back | L/ZL: left center | R/ZR: right center | Y: center angle (Forward) | X: center position","pause guide shows movement, L/R and Y angle with X last on one line")
	var hint_font: Font = bridge.hint.get_theme_font("font")
	var hint_size: int = bridge.hint.get_theme_font_size("font_size")
	for line: String in bridge.hint.text.split("\n"):
		check(hint_font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,hint_size).x<=bridge.hint.size.x,"pause instructions fit without clipping")
	await tap(JOY_BUTTON_Y)
	check(bridge.hint.text.contains("X: center position") and bridge.recenter_direction == "forward" and root.gui_get_focus_owner()==continue_button,"position center keeps pause selection and Forward")
	for mode in ["diagonal","up","auto","down","forward"]:
		await tap(JOY_BUTTON_X)
		check(bridge.recenter_direction == mode and root.gui_get_focus_owner() == continue_button,"Y changes the angle without moving pause focus: "+mode)
		check(bridge.hint.text.contains("Y: center angle ("+bridge._recenter_direction_name()+")") and bridge.hint.text.ends_with("X: center position"),"current angle is visible and X remains last: "+mode)
		check(not bridge.hint.text.contains("\n") and hint_font.get_string_size(bridge.hint.text,HORIZONTAL_ALIGNMENT_LEFT,-1,hint_size).x <= bridge.hint.size.x,"every angle hint fits on one line: "+mode)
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
	game._on_song_ended(); await frames()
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
	check(not bridge.gameplay_hud.visible,"result hides gameplay HUD")
	if not screenshot_dir.is_empty(): await frames(330)
	await capture("new-record")
	game._transition_game_state(game.gamestate_mapcomplete); await frames()
	check(bridge.result_repeat.is_visible_in_tree() and bridge.result_menu.is_visible_in_tree(),"result actions restored after name entry")
	check(not game.name_selector_canvas.ui_control.is_visible_in_tree(),"result hides name shortcuts")
	check_weapons(true,"result")
	await capture("result")
	game._restart_button(); await frames(8)
	check_weapons(false,"retry")
	check(bridge.gameplay_hud.visible,"retry restores statistics")
	game._main_menu_button(); await frames()
	game.menu._on_Search_Button_button_up(); await frames()
	check(game.highscore_keyboard.visible and bridge.keyboard_purpose.visible,"song search keyboard remains available")
	print("TV_LAYOUT_RESULT " + JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	bridge.request_exit()
