extends SceneTree

var checks := 0
var failures: Array[String] = []
var game
var prep
var pool_before: Array = []
var observed_proxies := 0
var observed_particles := false
var observed_shared_material := false
var progress_values: Array[float] = []
var screenshots := ""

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
	Engine.max_fps = 60
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshots = arg.trim_prefix("--screenshots=")
	call_deferred("run")

func observe() -> void:
	if not is_instance_valid(prep) or not prep.warming: return
	check(not game.song_player.playing and not game.menu.song_preview.playing,"warming stays silent")
	check(not game._startup_loading.finished and not game.get_node("SwitchAdapter").layer.visible,"warming finishes before home is revealed")
	check(pool_state() == pool_before,"warming preserves pooled gameplay state")
	var visible_count := 0
	for proxy: GeometryInstance3D in prep._proxies:
		if not proxy.is_visible_in_tree(): continue
		visible_count += 1
		observed_proxies += 1
		check(proxy.get_script() == null,"proxy has no gameplay callbacks")
		var camera: Camera3D = game.get_node("XROrigin3D/XRCamera3D")
		check(not camera.is_position_behind(proxy.global_position),"proxy in front of camera")
		check(camera.unproject_position(proxy.global_position).distance_to(root.get_visible_rect().get_center())<1.0,"proxy lies behind the loading screen center")
		if proxy is GPUParticles3D: observed_particles = observed_particles or proxy.emitting
		if proxy is MeshInstance3D:
			for node: Node in game.track.get_children():
				if node.has_method("is_released") and proxy.material_override == node.mi.material_override:
					observed_shared_material = true
	check(visible_count<=1,"preparation draws one proxy per batch")
	progress_values.append(game._startup_loading._progress.value)

func await_start() -> void:
	for i in 600:
		if not game._map_start_in_progress: return
		await frames(1)
	check(false,"song start completes within frame budget")

func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	prep = game._render_preparation
	var loading = game._startup_loading
	check(ProjectSettings.get_setting("application/boot_splash/image") == "res://game/data/beepsaber_logo.png","original static boot logo is configured")
	check(loading._loading.is_visible_in_tree() and loading._root.get_child_count() == 1,"resource loading is the only startup overlay at scene entry")
	check(root.disable_3d and game.menu._bg_img_loader._startup_paused,"scene and cover draws wait for the loading screen")
	check(not loading.finished and not game.get_node("SwitchAdapter").layer.visible,"menu starts hidden")
	pool_before = pool_state()
	check(pool_before.size()==24,"expected pool baseline")
	process_frame.connect(observe)
	while not game._startup_loading.finished: await frames(1)
	process_frame.disconnect(observe)
	check(prep.prepared and not prep.warming and prep.runs==1,"startup completes one resource preparation")
	check(not root.disable_3d and not game.menu._bg_img_loader._startup_paused,"scene and cover draws resume")
	check(prep.total_batches==prep.completed_batches and prep.total_batches>0,"progress counts completed batches")
	check(not progress_values.is_empty() and progress_values[0]==0,"startup progress starts at zero")
	for i in range(1,progress_values.size()): check(progress_values[i]>=progress_values[i-1],"startup progress is monotonic")
	check(game._startup_loading._progress.value==100,"startup progress ends at 100")
	check(observed_proxies>0 and observed_shared_material,"actual game materials are rendered")
	check(observed_particles,"cut particles emit during preparation")
	check(not is_instance_valid(prep._stage) and not game._startup_loading._layer.visible,"startup removes proxies and loading overlay")
	check(prep.warm_report.get("phase","")=="before_menu","report identifies pre-menu preparation")
	check(prep.warm_report.get("gpu_draw_completed",false)==(DisplayServer.get_name()!="headless"),"headless result never claims GPU rendering")
	check(prep.warm_report.get("worker_thread_compilation",true)==false,"preparation never claims background GL compilation")
	await frames(8)
	check(game.get_node("SwitchAdapter").layer.visible and not prep._status.visible,"home has no resource loading banner")
	var info = game.menu._all_songs[0]
	game.start_map(info,info.difficulty_beatmaps[0])
	game.start_map(info,info.difficulty_beatmaps[0])
	var event := InputEventAction.new(); event.action="ui_cancel"; event.pressed=true
	Input.parse_input_event(event)
	await await_start()
	check(prep.last_report.get("cancelled",false) and prep.runs==1,"B cancels pending song without discarding startup preparation")
	check(not game.song_player.playing and not prep._input_blocker.visible,"cancel restores menu interaction")
	game.start_map(info,info.difficulty_beatmaps[0])
	await await_start()
	check(game.song_player.playing and game.gamestate==game.gamestate_playing,"song starts after prior resource preparation")
	game._main_menu_button(); await frames(3)
	game.start_map(info,info.difficulty_beatmaps[0]); await await_start()
	check(prep.runs==1 and game.song_player.playing,"return and repeat reuse startup preparation")
	game._main_menu_button(); await frames(3)
	var bridge = game.get_node("SwitchAdapter")
	bridge.frame_max=0.0;bridge.frame_sum=0.0;bridge.diagnostic_time=0.0
	OS.delay_msec(350); await frames(2)
	check(bridge.frame_max>=0.3,"wall clock captures a long main-thread stall")
	print("RENDER_PREPARATION_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"proxies_observed":observed_proxies,"rendered":DisplayServer.get_name()!="headless","switch_verified":false}))
	game.queue_free();await frames(2)
	quit(0 if failures.is_empty() else 1)
