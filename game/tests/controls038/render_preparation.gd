extends SceneTree

var checks := 0
var failures: Array[String] = []
var game
var prep
var pool_before: Array = []
var observed_proxies := 0
var observed_particles := false
var observed_shared_material := false
var screenshots := ""
var captured_wait := false

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label); push_error(label)

func frames(count: int) -> void:
	for i in count: await process_frame

func pool_state() -> Array:
	var result: Array = []
	for node: Node in game.track.get_children():
		if node.has_method("is_released"):
			result.append([node.get_instance_id(),node.transform,node.is_released(),node.mi.visible,node.process_mode,node.piece_left.visible,node.piece_right.visible])
	return result

func _initialize() -> void:
	if DisplayServer.get_name() != "headless": Engine.max_fps = 60
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshots = arg.trim_prefix("--screenshots=")
	call_deferred("run")

func observe() -> void:
	if not is_instance_valid(prep) or not prep.warming: return
	check(not game.song_player.playing,"music stays stopped while warming")
	check(pool_state() == pool_before,"warming preserves pooled gameplay state")
	var visible_count := 0
	for proxy: GeometryInstance3D in prep._proxies:
		if not proxy.is_visible_in_tree(): continue
		visible_count += 1
		observed_proxies += 1
		check(proxy.get_script() == null,"proxy has no gameplay callbacks")
		var camera: Camera3D = game.get_node("XROrigin3D/XRCamera3D")
		check(not camera.is_position_behind(proxy.global_position),"proxy in front of camera")
		check(game.main_menu.ui_control.get_global_rect().has_point(camera.unproject_position(proxy.global_position)),"proxy centered behind opaque song panel")
		if proxy is GPUParticles3D: observed_particles = observed_particles or proxy.emitting
		if proxy is MeshInstance3D:
			for node: Node in game.track.get_children():
				if node.has_method("is_released") and proxy.material_override == node.mi.material_override:
					observed_shared_material = true
	check(visible_count<=1,"preparation draws one proxy per batch")

func capture_wait() -> void:
	if captured_wait or not prep.preparing: return
	captured_wait = true
	root.get_texture().get_image().save_png(screenshots.path_join("menu-wait.png"))

func await_start() -> void:
	for i in 600:
		if not game._map_start_in_progress: return
		await frames(1)
	check(false,"song start completes within frame budget")

func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	prep = game._render_preparation
	# Pause preparation by opening settings before its first draw; no test-only
	# switches in production. This also lets the splash disappear for captures.
	for i in 120:
		if game.get_node("SwitchAdapter").initialized: break
		await frames(1)
	game._transition_game_state(game.gamestate_settings)
	while not game._startup_intro.finished: await frames(1)
	await frames(5)
	check(prep.warming and not prep.prepared,"home automatically scheduled preparation")
	check(not prep._status.visible,"preparation stays out of settings")
	pool_before = pool_state()
	check(pool_before.size()==24,"expected pool baseline")
	process_frame.connect(observe)
	game._main_menu_button()
	await frames(2)
	check(game.main_menu.ui_control.is_visible_in_tree(),"home visible during background preparation")
	check(not prep._input_blocker.visible,"background preparation allows menu input")
	var completed: int = prep.completed_batches
	game._transition_game_state(game.gamestate_settings)
	await frames(4)
	var paused_batches: int = prep.completed_batches
	await frames(4)
	check(prep.completed_batches==paused_batches and paused_batches<=completed+1,"settings pauses batches after current draw")
	game._main_menu_button()
	await frames(2)
	var info = game.menu._all_songs[0]
	game.start_map(info,info.difficulty_beatmaps[0])
	check(game._map_start_in_progress and game.gamestate==game.gamestate_mapselection,"Play waits on song menu")
	check(prep._status.visible and prep._input_blocker.visible,"pending Play shows status and prevents duplicate actions")
	var runs_before: int = prep.runs
	game.start_map(info,info.difficulty_beatmaps[0])
	check(prep.runs==runs_before,"duplicate Play does not restart preparation")
	var event := InputEventAction.new()
	event.action="ui_cancel";event.pressed=true
	Input.parse_input_event(event)
	await await_start()
	check(prep.last_report.get("cancelled",false),"B cancels pending song")
	check(not game.song_player.playing and not prep._input_blocker.visible,"cancel restores menu interaction")
	await frames(4)
	check(prep.warming and prep.runs==runs_before,"cancel retains background preparation")
	check(not game.song_player.playing,"cancelled song never starts automatically")
	if not screenshots.is_empty(): RenderingServer.frame_post_draw.connect(capture_wait)
	game.start_map(info,info.difficulty_beatmaps[0])
	await await_start()
	process_frame.disconnect(observe)
	if not screenshots.is_empty(): RenderingServer.frame_post_draw.disconnect(capture_wait)
	check(prep.prepared and not prep.warming,"background preparation completes")
	check(observed_proxies>0 and observed_shared_material,"actual game materials are rendered")
	check(observed_particles,"cut particles emit during preparation")
	check(game.song_player.playing and game.gamestate==game.gamestate_playing,"music begins after preparation")
	check(not is_instance_valid(prep._stage) and not prep._status.visible and not prep._input_blocker.visible,"gameplay has no preparation overlay or proxies")
	check(prep.warm_report.get("gpu_draw_completed",false)==(DisplayServer.get_name()!="headless"),"headless result never claims rendering")
	check(prep.warm_report.get("worker_thread_compilation",true)==false,"batch preparation never claims background GL compilation")
	if not screenshots.is_empty():
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(screenshots.path_join("prepared-play.png"))
	game._main_menu_button()
	await frames(3)
	game.start_map(info,info.difficulty_beatmaps[0])
	await await_start()
	check(prep.runs==runs_before and game.song_player.playing,"repeat reuses prepared shaders")
	game._main_menu_button()
	await frames(3)
	var bridge = game.get_node("SwitchAdapter")
	bridge.frame_max=0.0;bridge.frame_sum=0.0;bridge.diagnostic_time=0.0
	OS.delay_msec(350)
	await frames(2)
	check(bridge.frame_max>=0.3,"wall clock captures a long main-thread stall")
	print("RENDER_PREPARATION_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"proxies_observed":observed_proxies,"rendered":DisplayServer.get_name()!="headless","switch_verified":false}))
	game.queue_free();await frames(2)
	quit(0 if failures.is_empty() else 1)
