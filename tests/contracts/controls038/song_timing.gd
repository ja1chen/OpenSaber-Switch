extends SceneTree
var checks := 0
var failures: Array[String] = []
var game
func check(ok: bool, label: String):
	checks += 1
	if not ok: failures.append(label); push_error(label)
func frames(n: int):
	for i in n: await process_frame; await physics_frame
func _initialize(): call_deferred("run")
func run():
	var timing = load("res://switch_adapter/song_timing.gd").new()
	check(is_equal_approx(timing.advance(1.0, 0.01, false, true), 1.01), "interpolate between audio mixes")
	check(is_equal_approx(timing.advance(1.0, 0.0, false, true), 1.01), "mix-boundary jitter cannot move clock backwards")
	check(is_equal_approx(timing.advance(3.0, 0.01, true, true), 1.01), "pause freezes chart clock")
	check(is_equal_approx(timing.advance(0.0, 1.0, false, false), 1.01), "stopped playback cannot advance notes")
	timing.reset()
	check(is_equal_approx(timing.advance(0.0, 0.0, false, true), 0.0), "restart resets monotonic clock")
	for bpm in [90.0, 120.0, 180.0]:
		var target_s: float = 8.0 * 60.0 / bpm
		check(is_equal_approx(timing.note_z(8, bpm, target_s), -0.8), "note at blade plane on beat: " + str(bpm))
		check(is_equal_approx(timing.beat_accuracy(-0.8), 1.0), "beat score uses same plane")
		check(is_equal_approx(timing.body_z(8, bpm, target_s), 0.0), "body obstacle plane remains unchanged")
		var half_beat_s: float = 0.5 * 60.0 / bpm
		check(is_equal_approx(timing.note_z(8, bpm, target_s-half_beat_s), -2.8), "spatial offset scales with tempo rather than fixed milliseconds")
	game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	await frames(55)
	var bridge = game.get_node("SwitchAdapter")
	var info = game.menu._all_songs[0]
	await game.start_map(info, info.difficulty_beatmaps[0]); await frames(3)
	game.song_player.stream_paused = true
	var map = load("res://game/Map.gd")
	map.current_info.beats_per_minute = 120
	map.song_time_s = 4.0; map.playback_clock_ready = true
	var note = root.get_node("GlobalReferences").cube_pool.acquire()
	note.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(8,1,1,0,8,0),8)
	check(bridge.process_physics_priority < game.process_physics_priority and game.process_physics_priority < note.process_physics_priority and note.process_physics_priority < game.left_saber.process_physics_priority, "pose, clock, notes, collision run in order")
	check(is_equal_approx(note.position.z, -0.8), "spawn aligns actual node with beat plane")
	for dt in [0.001, 0.0166667, 0.2, 0.5]:
		for i in 100: note._physics_process(dt)
		check(is_equal_approx(note.position.z, -0.8), "stalls and extra physics ticks cannot accumulate note movement")
	map.song_time_s = 4.2
	note._physics_process(0.001)
	check(is_equal_approx(note.position.z, 0.8), "note catches up directly to audio clock")
	var bomb = load("res://game/Bomb/Bomb.tscn").instantiate(); game.track.add_child(bomb)
	bomb.spawn(load("res://game/BeatmapInfo/BombInfo.gd").new(8,1,1),8)
	bomb._physics_process(0.5)
	check(is_equal_approx(bomb.position.z, note.position.z), "bomb and note keep their chart alignment")
	var wall = load("res://game/Wall/Wall.tscn").instantiate(); game.track.add_child(wall)
	wall.spawn(load("res://game/BeatmapInfo/ObstacleInfo.gd").new(8,2,0,0,1,3),8)
	wall._physics_process(0.5)
	check(is_equal_approx(wall.position.z+wall.half_depth,1.6), "wall front uses audio clock and original body plane")
	var arc = load("res://game/Arc/Arc.tscn").instantiate(); game.track.add_child(arc)
	arc.spawn(load("res://game/BeatmapInfo/ArcInfo.gd").new(0,8,1,1,8,1,9,2,1,8,1,0),8)
	arc._process(0.5)
	var path = arc.get_node("Path3D")
	var head = path.to_global(path.curve.get_point_position(0))
	check(is_equal_approx(head.z,note.global_position.z), "arc head stays attached to head-note timing")
	note.clear_from_track(); bomb.queue_free(); wall.queue_free(); arc.queue_free()
	# Query the actual collision geometry at a high-row note with the default
	# virtual hand pose. The old z=0 beat plane is beyond the blade here.
	game.set_physics_process(false); bridge.set_physics_process(false)
	game.left_saber.set_swingcast_enabled(false); game.right_saber.set_swingcast_enabled(false)
	game.left_controller.transform = Transform3D(Basis.IDENTITY, Vector3(-0.3,1.05,0.05))
	game.left_saber._anim.advance(1.1)
	game.left_saber.saber_visual._anim.advance(1.1)
	var probe = root.get_node("GlobalReferences").cube_pool.acquire()
	probe.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(8,1,2,0,1,0),8)
	probe.set_physics_process(false); probe.set_collision_disabled(false)
	probe.position.z = 0.0
	await frames(20)
	var saber = game.left_saber
	var query := PhysicsRayQueryParameters3D.create(saber.global_position, saber.saber_visual.tip.global_position)
	query.collide_with_areas = true; query.collide_with_bodies = false
	query.collision_mask = probe.get_node("BeepCube_Big").collision_layer
	var space = game.get_world_3d().direct_space_state
	check(space.intersect_ray(query).is_empty(), "default blade cannot reach high note at old beat plane")
	probe.position.z = -0.8; await frames(2)
	var collision = space.intersect_ray(query)
	print("GEOMETRY_PROBE ", {"from":query.from,"to":query.to,"note":probe.global_position,"collider":probe.get_node("BeepCube_Big/CollisionBig").global_transform,"shape":probe.get_node("BeepCube_Big/CollisionBig").shape.size,"mask":query.collision_mask,"disabled":probe.get_node("BeepCube_Big/CollisionBig").disabled,"result":str(collision)})
	check(not collision.is_empty() and collision.collider.get_parent() == probe, "actual blade reaches high note on the corrected beat plane")
	probe.clear_from_track(); game.set_physics_process(true); bridge.set_physics_process(true)
	game._main_menu_button(); await frames(3)
	await game.start_map(info, info.difficulty_beatmaps[0])
	check(not map.playback_clock_ready and map.song_time_s == 0.0, "new map starts with fresh clock instead of old song time")
	print("SONG_TIMING_RESULT " + JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	bridge.request_exit()
