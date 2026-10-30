extends SceneTree
var game
func _initialize() -> void:
	Engine.max_fps = 60
	call_deferred("run")
func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://reports"))
	image.save_png("user://reports/"+name+".png")
	print("RENDER_SAVED ",name," ",image.get_size())
func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(2.0).timeout
	await shot("original-menu-tv")
	var info = game.menu._all_songs[0]
	game.start_map(info,info.difficulty_beatmaps[0])
	await create_timer(3.2).timeout
	await shot("original-stage-tv")
	for cube in game.track.get_children():
		if cube.has_method("make_chain_head") and cube.mi.visible:
			cube.position = Vector3(-0.3,1.4,0)
			cube.cut(cube.which_saber,-cube.global_basis.y*3.0,Plane(Vector3.RIGHT,-0.3),game.left_controller)
			await shot("original-cut-tv")
			break
	game._on_song_ended()
	await create_timer(3.2).timeout
	await shot("original-score-tv")
	game.get_node("SwitchAdapter").request_exit()
