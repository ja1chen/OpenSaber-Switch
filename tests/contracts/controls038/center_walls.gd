extends SceneTree
var game
var checks := 0
var failures: Array[String] = []
var screenshot_dir := ""

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)

func frames(count: int = 2) -> void:
	for i in count: await process_frame

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshot_dir = arg.trim_prefix("--screenshots=")
	call_deferred("run")

func run() -> void:
	var settings = root.get_node("Settings")
	check(settings.hide_center_walls, "new installation defaults to hiding center walls")
	settings.config.set_value(settings.SECTION, "hide_center_walls", null)
	settings.save(); settings.hide_center_walls = false; settings.reload()
	check(settings.hide_center_walls, "existing config without new key uses enabled default")
	game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	while not game._startup_loading.finished: await frames(1)
	game._settings_button(); await frames()
	var panel = game.settings_panel
	var toggle: CheckButton = panel.hide_center_walls_control
	var bombs: CheckButton = panel.bombs_enabled_control
	check(toggle.get_parent() == bombs.get_parent() and toggle.get_index() == bombs.get_index()+1, "new setting is directly below Bombs Enabled")
	check(toggle.button_pressed and toggle.focus_mode != Control.FOCUS_NONE, "setting reflects default and supports controller focus")
	bombs.grab_focus()
	check(bombs.find_next_valid_focus() == toggle, "directional navigation includes the new setting")
	toggle.grab_focus(); await frames(3)
	var viewport_rect: Rect2 = panel.get_node("ScrollContainer").get_global_rect()
	check(viewport_rect.encloses(toggle.get_global_rect()), "focused toggle fits in scrolling settings viewport")
	if not screenshot_dir.is_empty():
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(screenshot_dir.path_join("center-walls-settings.png"))
	toggle.button_pressed = false; panel._on_apply_pressed()
	settings.hide_center_walls = true; settings.reload()
	check(not settings.hide_center_walls, "Apply persists disabled choice")
	game._settings_button(); await frames()
	check(not toggle.button_pressed, "reopening settings restores saved choice")
	toggle.button_pressed = true
	game.get_node("SwitchAdapter")._cancel()
	await frames()
	check(not settings.hide_center_walls and not toggle.button_pressed, "B cancels the unsaved toggle")
	settings.restore_defaults(); panel.set_controls_from_settings()
	await frames()
	check(settings.hide_center_walls and toggle.button_pressed, "restore defaults enables center wall hiding")
	game.set_physics_process(false)
	var map = load("res://game/Map.gd")
	var info = game.menu._all_songs[0]
	var fixtures: String = get_script().resource_path.get_base_dir().get_base_dir().get_base_dir().path_join("fixtures/v4")
	var directory := "user://center-wall-fixture/"
	DirAccess.make_dir_recursive_absolute(directory)
	for name in ["AudioData.dat", "Lightshow.dat"]:
		var file := FileAccess.open(directory+name, FileAccess.WRITE)
		file.store_string(FileAccess.get_file_as_string(fixtures.path_join(name))); file.close()
	var v4_info = load("res://game/BeatmapInfo/MapInfo.gd").new_v4(JSON.parse_string(FileAccess.get_file_as_string(fixtures.path_join("Info.dat"))), directory)
	# Four side-only spans and six central spans, including wide/overhead walls.
	var spans := [[0,1,0,5], [3,1,0,5], [-1,2,0,5], [4,1,0,5],
		[1,1,0,5], [2,1,0,5], [0,2,0,5], [-2,4,0,5], [0,4,0,5], [0,4,2,3]]
	for schema in [2,3,4]:
		var objects := []; var indexed := []; var definitions := []
		for span in spans:
			if schema == 2:
				objects.append({"_time":1,"_duration":2,"_lineIndex":span[0],"_width":span[1],"_type":1 if span[2]==2 else 0})
			else:
				objects.append({"b":1,"d":2,"x":span[0],"w":span[1],"y":span[2],"h":span[3]})
			indexed.append({"b":1,"i":definitions.size()})
			definitions.append({"d":2,"x":span[0],"w":span[1],"y":span[2],"h":span[3]})
		var data := {"_version":"2.6.0","_obstacles":objects} if schema==2 else {"version":"3.3.0","obstacles":objects}
		if schema == 4: data = {"version":"4.0.0","obstacles":indexed,"obstaclesData":definitions}
		var chosen = v4_info if schema==4 else info
		for hidden in [true,false]:
			settings.hide_center_walls = hidden
			check(map.load_beatmap(chosen,chosen.difficulty_beatmaps[0],data), "V%d map loads with hiding %s" % [schema,hidden])
			check(map.obstacle_stack.size()==10, "loading preserves authored walls for replay")
			map.song_time_s = 0; map.playback_clock_ready = true
			game.gamestate_playing._process_map(game)
			check(map.obstacle_stack.is_empty(), "filtered walls are consumed without blocking later walls")
			var walls := []
			for child in game.track.get_children():
				if child.scene_file_path == "res://game/Wall/Wall.tscn": walls.append(child)
			check(walls.size()==(4 if hidden else 10), "V%d spawns only side walls when enabled, all walls when disabled" % schema)
			for wall in walls:
				var shape: BoxShape3D = wall.get_node("WallMeshOrientation/WallArea/CollisionShape3D").shape
				if hidden: check(wall.position.x+shape.size.x/2<=-0.6+0.0001 or wall.position.x-shape.size.x/2>=0.6-0.0001, "kept collision areas stay outside middle two lanes")
				check(wall.visible and not wall.get_node("WallMeshOrientation/WallArea/CollisionShape3D").disabled, "retained walls keep their visuals and collision")
				wall.free()
	settings.restore_defaults()
	print("CENTER_WALLS_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"schemas":[2,3,4],"rendered":DisplayServer.get_name()!="headless","hardware_verified":false}))
	game.get_node("SwitchAdapter").request_exit()
