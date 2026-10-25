extends SceneTree
var failures: Array[String] = []
var checks := 0
var game
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func frames(n: int) -> void:
	for i in n: await process_frame; await physics_frame
func rows(path: String) -> Array:
	var result: Array = []
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var row = JSON.parse_string(line)
		check(row is Dictionary, "each persisted line is valid JSON")
		if row is Dictionary: result.append(row)
	return result
func _initialize(): call_deferred("run")
func run():
	game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	await frames(55)
	var bridge = game.get_node("SwitchAdapter")
	var info = game.menu._all_songs[0]
	await game.start_map(info, info.difficulty_beatmaps[0]); await frames(3)
	game.song_player.stream_paused = true
	var log = bridge.timing_diagnostics
	check(log.active, "real start_map activates timing diagnostics")
	log.finish()
	log.directory = "user://timing-test"
	log.begin(game, "dynamic")
	var note = root.get_node("GlobalReferences").cube_pool.acquire()
	note.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(32, 1, 1, 0, 8, 0), 0)
	var first_id = note.get_meta("timing_note_id")
	var points_before = root.get_node("Scoreboard").points
	var clock_before = game.song_player.get_playback_position()
	log.note_event("contact", game, note, 0, "accepted", "dynamic")
	for i in 20: log.note_event("rejected", game, note, 0, "input_motion_gate", "dynamic")
	check(log._pending.size() == 3, "duplicate rejection recorded only once per note/hand/reason")
	log.flush(); log.drain()
	check(log.writer_thread_id != OS.get_thread_caller_id(), "filesystem writes execute off the gameplay thread")
	var events = rows(log.directory.path_join("timing-latest.jsonl"))
	check(events[0].clock == "engine_playback_not_acoustic" and not events[0].nx_output_latency_implemented, "clock limitations are explicit")
	check(events[2].kind == "contact" and events[2].delta_ms < 0.0, "future note contact has negative early delta")
	check(events[2].blades.size() == 2 and events[2].blades[0].has("cast_tip"), "both visible and collision blade endpoints retained")
	check(not FileAccess.get_file_as_string(log.directory.path_join("timing-latest.jsonl")).contains(info.filepath), "no song path persisted")
	check(root.get_node("Scoreboard").points == points_before and game.song_player.get_playback_position() == clock_before, "observing leaves score and playback clock unchanged")
	# Exercise actual reject and accepted-contact hooks without changing the gates.
	var saber = game.left_saber
	var controller = saber.controller
	controller.set_meta("switch_pose_valid", false)
	saber._handle_area_collided(note.get_node("BeepCube_Big"))
	controller.set_meta("switch_pose_valid", true)
	controller.set_meta("switch_input_motion", true)
	saber.last_dt = 1.0/60.0
	saber.saber_end = controller.global_position + Vector3(0, 1, 0)
	saber.saber_end_past = saber.saber_end + Vector3(0.1, 0, 0)
	saber._handle_area_collided(note.get_node("BeepCube_Big"))
	log.flush(); log.drain()
	var text = FileAccess.get_file_as_string(log.directory.path_join("timing-latest.jsonl"))
	check(text.contains('"reason":"pose_invalid"'), "actual pose gate records rejection")
	check(text.contains('"timing_points"') and text.contains('"center_points"'), "actual cut score components persisted")
	check(not note.mi.visible and text.contains('"reason":"accepted"'), "actual accepted cut preserved with timing evidence")
	note = root.get_node("GlobalReferences").cube_pool.acquire()
	note.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(0, 1, 1, 0, 8, 0), 0)
	check(note.get_meta("timing_note_id") != first_id, "pooled note lifetimes receive distinct IDs")
	note.position.z = -0.801; note.speed = 8
	var map_script = load("res://game/Map.gd")
	map_script.song_time_s = 0.1; map_script.playback_clock_ready = true
	note._physics_process(1.0/60.0)
	note.on_miss()
	log.flush(); log.drain()
	text = FileAccess.get_file_as_string(log.directory.path_join("timing-latest.jsonl"))
	check(text.contains('"kind":"reference"') and text.contains('"kind":"miss"'), "actual reference crossing and miss hooks persist")
	var before: int = log.dropped
	for i in 500: log.append({"kind":"load", "payload":"a".repeat(1000)})
	check(log.dropped > before and log._pending_bytes <= log.MAX_PENDING_BYTES, "event storms remain bounded and report drops")
	log.flush(); log.drain()
	# Force multiple segments without time sleeps to verify rotation bounds.
	for batch in 10:
		log._rate = 0
		for i in 40: log.append({"kind":"bulk", "payload":"b".repeat(1000)})
		log.flush(); log.drain()
	for name in ["timing-latest.jsonl", "timing-previous.jsonl"]:
		var file = FileAccess.open(log.directory.path_join(name), FileAccess.READ)
		check(file != null and file.get_length() <= log.MAX_FILE_BYTES, "rolling file bounded: " + name)
		if file != null: file.close()
	var listed = DirAccess.get_files_at(log.directory)
	check(listed.size() == 2, "only two diagnostic segments retained")
	game._main_menu_button(); await frames(3)
	check(not log.active, "return menu closes and flushes diagnostics")
	# An unwritable diagnostic destination must never break gameplay.
	var blocked_path := "user://timing-blocked"
	var blocker := FileAccess.open(blocked_path, FileAccess.WRITE); blocker.store_string("fixture"); blocker.close()
	log.directory = blocked_path.path_join("child")
	log.begin(game, "dynamic"); log.flush(); log.drain()
	check(not log.active and log.error != OK, "write failures disable only diagnostics")
	print("TIMING_HELD begin")
	var held = load(get_script().resource_path.get_base_dir().path_join("held_timing_writer.gd")).new()
	held.directory = "user://timing-held"
	held.begin(game, "dynamic")
	held.flush()
	print("TIMING_HELD dispatched")
	check(held._writer != null and held._writer.is_alive(), "flush returns while worker is deliberately blocked")
	for i in 1000: held.append({"kind":"storm", "value":"x".repeat(1000)})
	check(held._pending_bytes <= held.MAX_PENDING_BYTES, "blocked writer cannot cause unbounded backlog")
	print("TIMING_HELD finishing")
	held.finish()
	print("TIMING_HELD releasing")
	held.gate.post()
	held.drain()
	print("TIMING_HELD drained")
	check(held._writer == null and held._file == null, "exit drains worker and closes file on worker thread")
	print("TIMING_DIAGNOSTICS_RESULT " + JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	bridge.request_exit()
