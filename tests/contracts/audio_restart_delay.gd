extends SceneTree
var failures: Array[String] = []
func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()
func _run() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(0.8).timeout
	if FileAccess.file_exists("res://switch_adapter/audio_restart_gate.gd"):
		var gate = load("res://switch_adapter/audio_restart_gate.gd")
		for row in [[0.0,0,true],[0.1,0,true],[0.4,0,false],[1.2,1200,true],[20.0,1200,false],[60.0,60000,true],[-1.0,1000,false],[INF,1000,false],[NAN,1000,false],[0.0,-1,false]]:
			if gate.ready(row[0],row[1]) != row[2]: failures.append("reset gate truth table: "+str(row))
	game.set_physics_process(false)
	var info = game.menu._all_songs[0]
	game.start_map(info, info.difficulty_beatmaps[0])
	await create_timer(1.2).timeout
	var first_position: float = game.song_player.get_playback_position()
	game.set_physics_process(true)
	await create_timer(0.2).timeout
	if not game._audio_synced_after_restart: failures.append("map clock must recover when first physics tick occurs after 0.5 seconds")
	print("AUDIO_RESTART_DELAY_RESULT ",JSON.stringify({"first_physics_playback":first_position,"synced":game._audio_synced_after_restart,"failures":failures,"simulated_delayed_physics":true,"hardware_verified":false,"audio_listened":false}))
	game.get_node("SwitchAdapter").request_exit()
	if not failures.is_empty(): quit(1)
