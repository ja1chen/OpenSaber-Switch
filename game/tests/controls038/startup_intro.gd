extends SceneTree
var game
var intro
var checks := 0
var failures: Array[String] = []
var screenshots := ""
var captured := false
var captured_loading := false
var captured_loading_progress := false
var saw_loading := false
var tested_loading_input := false
var draws_after_intro := 0
var saw_fade_in := false
var saw_fade_out := false
var saw_black_end := false
var captured_fade_in := false
var captured_fade_out := false
var captured_black := false

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label);push_error(label)

func frames(n: int) -> void:
	for i in n: await process_frame

func after_draw() -> void:
	if is_instance_valid(intro) and intro.phase=="preparing" and not captured_loading and not screenshots.is_empty():
		captured_loading = true
		root.get_texture().get_image().save_png(screenshots.path_join("startup-loading.png"))
	if is_instance_valid(intro) and intro.phase=="preparing" and not captured_loading_progress and not screenshots.is_empty():
		var prep = game._render_preparation
		if prep.total_batches>0 and prep.completed_batches>=prep.total_batches*0.5:
			captured_loading_progress = true
			var image := root.get_texture().get_image()
			image.save_png(screenshots.path_join("startup-loading-progress.png"))
			var bar: Rect2 = intro._progress.get_global_rect()
			var fill := image.get_pixelv(Vector2i(bar.position+Vector2(bar.size.x*0.2,bar.size.y*0.5)))
			check(fill.b>0.5 and fill.g>0.5,"completed resource batches visibly fill the progress bar")
	if not is_instance_valid(intro): return
	if intro.finished: draws_after_intro += 1
	if not screenshots.is_empty():
		var alpha: float=intro._picture.modulate.a
		if intro.playing and intro.position_seconds<0.4 and alpha>0.1 and alpha<0.4 and not captured_fade_in:
			captured_fade_in=true
			root.get_texture().get_image().save_png(screenshots.path_join("fade-in.png"))
		if intro.playing and intro.position_seconds>intro._duration-0.4 and alpha>0.1 and alpha<0.4 and not captured_fade_out:
			captured_fade_out=true
			root.get_texture().get_image().save_png(screenshots.path_join("fade-out.png"))
		if intro.phase=="ending" and not captured_black:
			captured_black=true
			var black:=root.get_texture().get_image()
			black.save_png(screenshots.path_join("black-end.png"))
			check(black.get_pixel(640,360).get_luminance()<0.01,"last video frame is fully black before menu")

	if not screenshots.is_empty() and intro.playing and intro.displayed_index>=40 and not captured:
		captured = true
		var img := root.get_texture().get_image()
		img.save_png(screenshots.path_join("intro.png"))
		var rect: Rect2=intro.content_rect()
		check(img.get_pixelv(Vector2i(rect.position+Vector2(2,2))).get_luminance()<0.01,"rounded image corner is black")
		check(img.get_pixelv(Vector2i(Vector2(rect.end.x-3,rect.position.y+2))).get_luminance()<0.01,"opposite rounded corner is black")
		for point: Vector2i in [Vector2i(20,360),Vector2i(1260,360),Vector2i(640,20),Vector2i(640,700)]:
			check(img.get_pixelv(point).get_luminance()<0.01,"black margin around every side")

func _initialize() -> void:
	Engine.max_fps=60
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):screenshots=arg.trim_prefix("--screenshots=")
	if DisplayServer.get_name()!="headless":RenderingServer.frame_post_draw.connect(after_draw)
	call_deferred("run")

func run() -> void:
	game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	intro=game._startup_intro
	check(game.get_node_or_null("GodotSplash")==null,"old 3D splash is not instantiated")
	check(intro._root.get_child_count()==3 and intro._root.get_child(0)==intro._picture and intro._root.get_child(1)==intro._warm_cover,"startup overlay contains one video and a loading panel, no duplicate logo")
	check(ProjectSettings.get_setting("application/boot_splash/image")=="res://game/data/beepsaber_logo.png","original engine boot logo retained")
	check(root.disable_3d and intro._layer.visible,"opaque startup layer covers stage from scene entry")
	check(not game.menu.song_preview.playing and not intro._audio.playing,"scene entry has no preview or clip audio")
	await frames(2)
	check(not game.get_node("SwitchAdapter").layer.visible,"menu hidden before clip")
	for i in 600:
		if intro.playing:break
		await frames(1)
	check(intro.playing and not intro.finished,"clip starts")
	var loader = game.menu._bg_img_loader
	var cover_callbacks: Array[int] = []
	loader.load_texture("res://game/data/beepsaber_logo.png",func(_texture, _main, index): cover_callbacks.append(index),false,999)
	var covers_queued: int = loader._queue.size()
	await frames(3)
	check(loader._intro_paused and loader._queue.size()==covers_queued and cover_callbacks.is_empty(),"cover work stays queued throughout the video")
	check(game.get_node_or_null("GodotSplash")==null and intro.phase=="clip","clip starts without an extra logo phase")
	check(intro._audio.playing and not game.menu.song_preview.playing,"clip soundtrack plays without song preview")
	check(game._render_preparation.completed_batches==0,"shader preparation does not interrupt intro")
	check(root.disable_3d and intro._layer.visible,"clip covers stage and suspends 3D drawing")
	var rect: Rect2=intro.content_rect()
	check(rect.position.x>=39.5 and rect.position.y>=39.5 and intro._root.size.x-rect.end.x>=39.5 and intro._root.size.y-rect.end.y>=39.5,"content has margin on all four sides")
	check(rect.size.y<=480.1,"video is reduced to 480 logical pixels high")
	check(intro._picture.material.get_shader_parameter("radius_px")==24.0,"rounded corners configured")
	check(rect.get_center().distance_to(intro._root.size*0.5)<0.1,"clip is centered")
	check(absf(rect.size.x/rect.size.y-896.0/880.0)<0.0001,"clip aspect ratio unchanged")
	var event:=InputEventAction.new();event.action="ui_accept";event.pressed=true
	Input.parse_input_event(event)
	await frames(2)
	check(not game._map_start_in_progress,"menu cannot start gameplay through intro")
	var started: int=intro._started_usec
	for i in 600:
		if intro.finished:break
		check(not game.menu.song_preview.playing,"song music remains silent throughout clip")
		var alpha: float=intro._picture.modulate.a
		if intro.playing and alpha>0.0 and alpha<0.95:
			if intro.position_seconds<0.4:saw_fade_in=true
			if intro.position_seconds>intro._duration-0.4:saw_fade_out=true
		if intro.phase=="preparing":
			saw_loading = true
			check(intro._loading.visible and intro._layer.visible,"startup loading is opaque before home")
			if not loader._intro_paused: check(intro.loading_frame_presented,"cover work resumes only after the loading screen was presented")
			if game._render_preparation.warming:
				check(intro.loading_frame_presented and not root.disable_3d,"loading UI is presented before real 3D preparation")
			if not tested_loading_input:
				tested_loading_input = true
				for action: String in ["ui_accept","ui_cancel"]:
					var blocked := InputEventAction.new(); blocked.action=action; blocked.pressed=true
					Input.parse_input_event(blocked)
				check(not intro.finished and not game._map_start_in_progress,"A and B do not skip startup preparation")
			check(not game.get_node("SwitchAdapter").layer.visible and not game.menu.song_preview.playing,"loading keeps home and preview hidden")
			check(intro._progress.get_global_rect().get_center().distance_to(intro._root.size*0.5)<1.0,"progress bar is centered")
			check(intro._loading_label.global_position.y>intro._progress.get_global_rect().end.y,"loading text sits below the bar")
		if intro.phase=="ending":
			saw_black_end=true
			check(alpha==0.0 and not game.get_node("SwitchAdapter").layer.visible,"menu remains hidden while ending in black")
		await frames(1)
	var elapsed:=float(Time.get_ticks_usec()-started)/1000000.0
	check(saw_fade_in and saw_fade_out,"video fades in and out within the original duration")
	check(saw_black_end,"black ending is presented before completion")
	check(intro.finished and intro.report.get("success",false),"clip completes successfully")
	check(not loader._intro_paused,"cover work resumes after the clip")
	for i in 60:
		if not cover_callbacks.is_empty(): break
		await frames(1)
	check(cover_callbacks==[999],"deferred cover request completes exactly once")
	check(intro.report.get("clip_elapsed_seconds",0)>4.6 and intro.report.get("clip_elapsed_seconds",99)<6.0,"clip keeps original duration separately from resource loading")
	check(saw_loading and game._render_preparation.prepared and intro._progress.value==100,"resource loading finishes before menu reveal")
	check(intro.displayed_frames>=60,"worker presents moving frames throughout playback")
	check(not intro._audio.playing and not intro._worker.is_started() and intro._payload.is_empty(),"clip releases soundtrack, worker and compressed frames")
	check(not root.disable_3d and not intro._layer.visible,"stage drawing resumes after clip")
	for i in 12:
		if game.menu.song_preview.playing:break
		await frames(1)
	check(game.get_node("SwitchAdapter").layer.visible and game.menu.song_preview.playing,"menu appears and starts preview after intro")
	if DisplayServer.get_name()!="headless":check(draws_after_intro>0,"menu audio follows a completed post-intro draw")
	if not screenshots.is_empty():
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(screenshots.path_join("menu-after-intro.png"))
	game.menu.song_preview.stop()
	await create_timer(0.05).timeout
	print("STARTUP_INTRO_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"intro":intro.report,"elapsed_seconds":elapsed,"content_rect":str(rect),"rendered":DisplayServer.get_name()!="headless","switch_verified":false}))
	if DisplayServer.get_name()!="headless":RenderingServer.frame_post_draw.disconnect(after_draw)
	game.queue_free();await frames(3);quit(0 if failures.is_empty() else 1)
