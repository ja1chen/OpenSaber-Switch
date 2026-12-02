extends SceneTree

var checks := 0
var failures: Array[String] = []
var game
var driver
var event_class
var map_class
var fixture_dir := ""
var screenshot_dir := ""
var replay_results: Array = []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)

func frames(n: int) -> void:
	for i in n: await process_frame

func lights() -> Array:
	return [driver.diagonal_lasers_holder,driver.square_lasers_holder,driver.left_waving_lasers_holder,driver.right_waving_lasers_holder,driver.track_lights_holder]

func visible_count() -> int:
	var count := 0
	for holder in lights():
		if holder.is_visible_in_tree(): count += 1
	return count

func setup_lights(events: Array) -> Dictionary:
	return load("res://switch_adapter/stage_lighting.gd").initialize(driver,events,Color.RED,Color.BLUE)

func _initialize() -> void:
	if DisplayServer.get_name()!="headless": Engine.max_fps=60
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fixtures="): fixture_dir=arg.trim_prefix("--fixtures=")
		if arg.begins_with("--screenshots="): screenshot_dir=arg.trim_prefix("--screenshots=")
	call_deferred("run")

func run() -> void:
	game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	while not game._startup_loading.finished: await frames(1)
	var info=game.menu._all_songs[0]
	await game.start_map(info,info.difficulty_beatmaps[0])
	game.song_player.stop()
	game.set_physics_process(false)
	event_class=load("res://game/BeatmapInfo/EventInfo.gd")
	map_class=load("res://game/Map.gd")
	driver=game.event_driver
	var standing := game.standing_ground.get_node("Node3D/cutFloor") as MeshInstance3D
	var platform_material := standing.material_override as StandardMaterial3D
	var runway := driver.get_node("Level/floor") as MeshInstance3D
	var extension := driver.get_node("Level/NearFloorExtension") as MeshInstance3D
	check(platform_material.albedo_texture == game.standing_ground.sub_viewport.get_texture() and is_zero_approx(platform_material.metallic),"standing platform retains its original material")
	check(platform_material.emission_texture == game.standing_ground.sub_viewport.get_texture(),"saber marks retain their emission texture")
	check(runway.global_position.y < standing.global_position.y and extension.global_position.y < standing.global_position.y,"runway and extension are under the platform")
	for index in 5:
		var line := runway.get_node("line%d" % index) as MeshInstance3D
		check(line.global_position.y < standing.global_position.y,"runway line %d stays below the platform" % index)
	check(extension.material_override == runway.material_override,"near extension follows the original floor lighting")
	setup_lights([])
	check(visible_count()==5,"no-lightshow map keeps stage ambience")
	var unsupported: Array=[event_class.new(1,6,5,1),event_class.new(2,7,1,1)]
	# Reproduce the previous regression on the same stage and input.
	driver.set_all_off()
	for e in unsupported: driver.process_event(e)
	check(visible_count()==0,"negative control: unsupported events leave old initialization black")
	var report:=setup_lights(unsupported)
	for e in unsupported: driver.process_event(e)
	check(visible_count()==5 and report.ambient_channels==5,"unsupported-only event lists preserve ambient stage")
	var partial: Array=[event_class.new(1,0,0,0),event_class.new(12,0,1,1)]
	setup_lights(partial)
	check(not lights()[0].visible and visible_count()==4,"only authored light channels start off")
	driver.process_event(partial[0])
	check(not lights()[0].visible,"authored blackout remains respected")
	driver.process_event(partial[1])
	check(visible_count()==5,"supported events restore authored channel")
	var full: Array=[]
	for i in 5: full.append(event_class.new(0,i,1,1))
	setup_lights(full)
	check(visible_count()==0,"fully authored lighting starts off unchanged")
	for e in full: driver.process_event(e)
	check(visible_count()==5,"all supported event channels turn on")
	for i in 5: check(is_equal_approx(float(driver.sphere_material.get_shader_parameter("bg_%d_intensity"%i)),1.0),"sphere shader follows event intensity")
	driver.process_event(event_class.new(0,8,1,1))
	var rotation: Vector3=driver.ring_holder.get_child(0).rotation
	await frames(8)
	check(driver.ring_holder.get_child(0).rotation!=rotation,"ring animation advances after preparation")
	driver.disabled=true
	setup_lights(full)
	for e in full: driver.process_event(e)
	check(not driver.ring_holder.visible and not lights()[1].visible and not lights()[2].visible and not lights()[3].visible,"disabled stage setting stays respected")
	driver.disabled=false
	# Optional local device fixtures never enter a PCK or published artifact.
	if not fixture_dir.is_empty():
		for map_index in 5:
			var path:=fixture_dir.path_join("map-%d"%map_index)+"/"
			var map_info=map_class.load_map_info(path)
			check(map_info!=null,"device fixture info loads")
			if map_info==null:continue
			var diff=map_info.difficulty_beatmaps[0]
			var data=JSON.parse_string(FileAccess.get_file_as_string(path+diff.beatmap_filename))
			check(map_class.load_beatmap(map_info,diff,data),"device fixture beatmap loads")
			var events: Array=map_class.event_stack.duplicate()
			var initial:=setup_lights(events)
			var processed:=0
			var maximum_visible:=visible_count()
			for beat in range(65):
				while not events.is_empty() and events[-1].beat<=beat:
					driver.process_event(events.pop_back());processed+=1
				await frames(1)
				maximum_visible=maxi(maximum_visible,visible_count())
				if beat==16 and not screenshot_dir.is_empty():
					await RenderingServer.frame_post_draw
					root.get_texture().get_image().save_png(screenshot_dir.path_join("stage-%d.png"%map_index))
			check(processed>0 and maximum_visible>0,"device fixture stage is visible while events play")
			replay_results.append({"fixture":map_index,"events_processed_through_beat64":processed,"maximum_visible_groups":maximum_visible,"initial":initial})
	print("STAGE_LIGHTING_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"replays":replay_results,"rendered":DisplayServer.get_name()!="headless","switch_verified":false}))
	game.queue_free();await frames(3)
	quit(0 if failures.is_empty() else 1)
