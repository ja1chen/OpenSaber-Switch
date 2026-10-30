extends SceneTree
var game
func _initialize() -> void:
	Engine.max_fps=60
	_run.call_deferred()
func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://reports"))
	image.save_png("user://reports/"+name+".png")
	print("SETTINGS_RENDER_SAVED ",name," ",image.get_size())
func _run() -> void:
	game=load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.0).timeout
	game._settings_button()
	await create_timer(0.3).timeout
	await shot("settings32-top-cloud")
	game.settings_panel.get_node("ScrollContainer").scroll_vertical=2000
	await create_timer(0.3).timeout
	await shot("settings32-bottom-cloud")
	game._on_settings_Panel_apply()
	root.get_node("Settings").saber_visual=1
	await process_frame
	var info=game.menu._all_songs[0]
	game.start_map(info,info.difficulty_beatmaps[0])
	await create_timer(5.2).timeout
	print("STAGE_DIAG playback=",game.song_player.get_playback_position()," synced=",game._audio_synced_after_restart," track_count=",game.track.get_child_count()," physics=",Engine.get_physics_frames())
	await shot("particles32-stage-cloud")
	var did_cut := false
	for cube in game.track.get_children():
		if cube.get_script() == load("res://game/BeepCube/BeepCube.gd") and cube.mi.visible:
			cube.position=Vector3(-0.3,1.4,0)
			cube.cut(cube.which_saber,-cube.global_basis.y*3.0,Plane(Vector3.RIGHT,-0.3),game.left_controller)
			await shot("particles32-cut-cloud")
			did_cut = true
			break
	print("SETTINGS_RENDER_COMPLETE cloud_only=true audio=Dummy synthetic_cut=", did_cut)
	game.get_node("SwitchAdapter").request_exit()
