extends SceneTree
var checks := 0
var failures: Array[String] = []
func _initialize() -> void:
	Engine.max_fps = 120
	_run.call_deferred()
func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error(label)
func _run() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	while not game._startup_loading.finished: await process_frame
	var settings = root.get_node("Settings")
	var original := {}
	for key in settings.default_values: original[key] = settings.get(key)
	game._settings_button()
	await process_frame
	await process_frame # Canvas visibility is synchronized by the bridge's _process.
	var panel = game.settings_panel
	check(not game.map_source_dialogs.visible,"TV settings must not be covered by original side-positioned source chooser")
	check(not game.get_node("SwitchAdapter").source_canvas.ui_control.is_visible_in_tree(),"flattened source chooser is hidden while settings are open")
	var scroll = panel.get_node("ScrollContainer")
	check(scroll.get_node("VBox").size.x <= scroll.size.x,"original settings controls fit without horizontal clipping")
	check(scroll.follow_focus,"directional focus scrolls original settings vertically")
	for key in ["d_background","left_saber_rotz_control","right_saber_rotz_control"]:
		var control = panel.get(key)
		check(control.get_global_rect().end.x <= scroll.get_global_rect().end.x,"right edge remains inside settings viewport: "+key)
	var bindings := {
		"thickness":"saber_thickness", "cube_cuts_falloff":"cut_blocks",
		"color_left":"left_saber_col", "color_right":"right_saber_col",
		"saber_tail":"saber_tail_control", "glare":"glare_control",
		"show_debug_info":"show_debug_control", "bombs_enabled":"bombs_enabled_control",
		"hide_center_walls":"hide_center_walls_control",
		"events":"d_background", "saber_visual":"saber_control", "ui_volume":"ui_volume_slider",
		"left_saber_offset_pos":"left_saber_posx_control", "left_saber_offset_rot":"left_saber_rotx_control",
		"right_saber_offset_pos":"right_saber_posx_control", "right_saber_offset_rot":"right_saber_rotx_control",
		"disable_map_color":"disable_map_color_control", "player_height_offset":"player_height_offset_control",
		"audio_master":"audio_master_control", "audio_music":"audio_music_control", "audio_sfx":"audio_sfx_control",
		"spectator_view":"spectator_view_control", "spectator_hud":"spectator_hud_control"}
	check(bindings.size()==settings.default_values.size(),"every original persisted setting has an audited UI binding")
	for key in settings.default_values:
		var control = panel.get(bindings[key])
		check(control is Control and control.is_visible_in_tree(),"original setting visible: "+key)
		if key.begins_with("spectator_"):
			check(control.disabled and control.text.contains("unavailable"),"second-window limitation is explicit: "+key)
		else:
			check(control.focus_mode != Control.FOCUS_NONE,"original setting keyboard focus: "+key)
	var changed := {
		"thickness":1.2,"cube_cuts_falloff":false,"color_left":Color(0.2,0.7,0.4),"color_right":Color(0.6,0.3,0.8),
		"saber_tail":false,"glare":false,"show_debug_info":true,"bombs_enabled":false,"events":false,"saber_visual":0,
		"hide_center_walls":false,
		"ui_volume":5.0,"left_saber_offset_pos":Vector3(0.1,0.02,0.03),"left_saber_offset_rot":Vector3(2,3,4),
		"right_saber_offset_pos":Vector3(-0.1,0.04,0.05),"right_saber_offset_rot":Vector3(-2,-3,-4),
		"disable_map_color":true,"player_height_offset":0.12,"audio_master":0.6,"audio_music":0.5,"audio_sfx":0.4,
		"spectator_view":false,"spectator_hud":true}
	for key in changed: settings.set(key,changed[key])
	await process_frame
	await physics_frame
	check(is_equal_approx(game.left_saber.saber_visual.light_mesh.scale.x,1.2),"default saber thickness propagates")
	check(not game.left_saber.saber_visual.tail.visible and not game.right_saber.saber_visual.tail.visible,"both original trails obey toggle")
	check(game.left_saber.saber_visual._mat.get_shader_parameter("color").is_equal_approx(changed.color_left),"left saber material gets original color")
	check(game.right_saber.saber_visual._mat.get_shader_parameter("color").is_equal_approx(changed.color_right),"right saber material gets original color")
	check(game.left_saber.extra_offset_pos.is_equal_approx(changed.left_saber_offset_pos),"left position trim preserved")
	check(game.right_saber.extra_offset_rot.is_equal_approx(changed.right_saber_offset_rot),"right rotation trim preserved")
	check(game.event_driver.disabled,"original background events disabled by setting")
	check(not game.get_node("WorldEnvironment").environment.glow_enabled,"original glow toggle propagates, not image equivalence")
	check(is_equal_approx(game.xr_origin.position.y,0.12),"saved height parent remains effective")
	for row in [["Master",0.6],["Music",0.5],["SFX",0.4],["UI",0.4]]:
		check(is_equal_approx(db_to_linear(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(row[0]))),row[1]),"original audio bus setter: "+row[0])
	settings.save()
	for key in original: settings.set(key,original[key])
	settings.reload()
	for key in changed: check(settings.get(key)==changed[key],"setting survives save/reload: "+key)
	var saved_bytes := FileAccess.get_file_as_bytes("user://config.ini")
	panel._restore_defaults()
	await process_frame
	await process_frame
	check(FileAccess.get_file_as_bytes("user://config.ini") == saved_bytes, "restoring defaults does not write the saved configuration")
	for key in settings.default_values:
		check(settings.get(key)==settings.default_values[key], "pending default applied: "+key)
	settings.reload()
	for key in changed: check(settings.get(key)==changed[key], "reload cancels pending default: "+key)
	settings.saber_visual=1
	await process_frame
	await process_frame
	check(game.left_saber.saber_visual.scene_file_path.ends_with("particles_saber.tscn"),"original particle saber can be selected")
	check(game.right_saber.saber_visual.get_node_or_null("CPUParticles3D") != null,"original CPU particles node retained")
	settings.saber_visual=0
	await process_frame
	check(game.left_saber.saber_visual.scene_file_path.ends_with("default_saber.tscn"),"return to original default saber")
	for key in original: settings.set(key,original[key])
	settings.save()
	await process_frame
	print("SETTINGS_PARITY_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"persisted_original_settings":bindings.size(),"hardware_verified":false,"gpu_image_equivalence":false,"audio_listened":false,"particle_thickness":"Original particle saber intentionally ignores thickness"}))
	for node in root.find_children("*","",true,false):
		if node is AudioStreamPlayer or node is AudioStreamPlayer3D:
			node.stop()
			node.stream = null
	await create_timer(0.1).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
