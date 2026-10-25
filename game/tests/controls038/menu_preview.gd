extends SceneTree

var game
var menu
var checks := 0
var failures: Array[String] = []
var visible_menu_draws := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)

func frames(count: int) -> void:
	for i in count: await process_frame

func after_draw() -> void:
	if is_instance_valid(menu) and menu._preview_menu_visible(): visible_menu_draws += 1

func _initialize() -> void:
	if DisplayServer.get_name() != "headless":
		Engine.max_fps = 60
		RenderingServer.frame_post_draw.connect(after_draw)
	call_deferred("run")

func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	menu = game.menu
	var splash: Node = game.get_node("GodotSplash")
	splash.process_mode = Node.PROCESS_MODE_DISABLED
	check(not menu.song_preview.playing and menu.song_preview.stream == null,"playlist initialization does not load or play preview")
	await frames(12)
	check(game.get_node("SwitchAdapter").initialized,"TV menu initializes during splash")
	check(not menu._startup_preview_ready and not menu.song_preview.playing,"splash prevents startup preview")
	menu._select_song(1)
	menu._select_song(2)
	await frames(12)
	check(menu.song_preview.stream == null and menu.get_node("song_prev/stop_prev").is_stopped(),"selection changes during splash stay silent without starting preview timer")
	# A slow startup cannot expire a fixed-delay audio gate.
	OS.delay_msec(400)
	await frames(2)
	check(not menu.song_preview.playing,"slow startup remains silent while splash exists")
	# Removing the splash while another screen is open must not start audio.
	game._transition_game_state(game.gamestate_settings)
	splash.queue_free()
	await frames(6)
	check(not menu._startup_preview_ready and not menu.song_preview.playing,"startup preview waits for the actual song menu")
	game._main_menu_button()
	check(not menu.song_preview.playing,"state transition alone does not start preview")
	for i in 20:
		if menu.song_preview.playing: break
		await frames(1)
	check(menu.song_preview.playing and menu._startup_preview_ready,"preview starts after menu becomes visible")
	if DisplayServer.get_name() != "headless": check(visible_menu_draws>0,"a visible menu draw completed before audio start")
	var selected = menu._currently_selected_songlist_ref[menu.current_selected]
	check(menu.song_preview.stream == load(selected.filepath+selected.song_filename),"startup uses latest selected song")
	check(not menu.get_node("song_prev/stop_prev").is_stopped(),"preview duration begins with playback")
	menu._on_stop_prev_timeout()
	await frames(6)
	check(not menu.song_preview.playing,"expired preview does not automatically restart")
	menu._select_song(0)
	check(menu.song_preview.playing,"normal song selection still starts preview")
	selected = menu._currently_selected_songlist_ref[0]
	game.start_map(selected,selected.difficulty_beatmaps[0])
	check(not menu.song_preview.playing,"Play stops preview before preparation")
	for i in 500:
		if not game._map_start_in_progress:break
		await frames(1)
	check(game.song_player.playing and not menu.song_preview.playing,"gameplay music does not overlap preview")
	game.song_player.stop()
	menu.song_preview.stop()
	await create_timer(0.05).timeout # Let the audio mixer release its playback reference.
	print("MENU_PREVIEW_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"visible_menu_draws":visible_menu_draws,"rendered":DisplayServer.get_name()!="headless","switch_verified":false}))
	if DisplayServer.get_name() != "headless": RenderingServer.frame_post_draw.disconnect(after_draw)
	game.queue_free();await frames(3)
	quit(0 if failures.is_empty() else 1)
