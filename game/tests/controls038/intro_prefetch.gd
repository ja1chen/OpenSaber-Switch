extends SceneTree
## Exercise the real worker queue, startup clock and recovery after a long frame.
var failures: Array[String] = []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func _initialize() -> void:
	Engine.max_fps = 60
	create_timer(40.0).timeout.connect(func(): push_error("INTRO_PREFETCH_TIMEOUT"); quit(2))
	run.call_deferred()

func run() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	var intro = game._startup_intro
	while not intro.playing: await process_frame
	check(intro._fps==20 and intro._source_size==Vector2(448,440), "candidate uses the expected clip rate and dimensions")
	var queue_max := 0
	var ahead_seen := false
	var ordered := true
	var monotonic := true
	var last_index: int = intro.displayed_index
	var injected_stall := false
	var recovered_after_stall := false
	var index_before_stall := -1
	while not intro.finished:
		if intro.playing:
			intro._mutex.lock()
			var queue: Array = intro._decode_queue.duplicate()
			var requested: int = intro._requested
			intro._mutex.unlock()
			queue_max = maxi(queue_max,queue.size())
			var previous := -1
			for item: Dictionary in queue:
				if int(item.index)<=previous: ordered=false
				previous=int(item.index)
				if int(item.index)>requested: ahead_seen=true
			if intro.displayed_index < last_index: monotonic=false
			last_index = intro.displayed_index
			if not injected_stall and intro.position_seconds>1.0:
				injected_stall = true
				index_before_stall = intro.displayed_index
				OS.delay_msec(180)
			elif injected_stall and intro.displayed_index>=index_before_stall+3:
				recovered_after_stall = true
		await process_frame
	check(ahead_seen, "worker decoded a future frame before its display deadline")
	check(queue_max<=3 and ordered, "lookahead queue remains bounded and ordered")
	check(monotonic, "displayed frame indices never move backward")
	check(injected_stall and recovered_after_stall, "playback catches up after a long main-thread stall")
	check(intro.report.get("success",false) and intro.displayed_frames>=75, "the clip completes with moving frames")
	check(intro.report.get("clip_elapsed_seconds",0)>4.6 and intro.report.get("clip_elapsed_seconds",99)<6.0, "original audio duration survives the frame-rate change")
	check(not intro._worker.is_started() and intro._decode_queue.is_empty(), "the worker and prefetched images are released")
	print("INTRO_PREFETCH_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"frames_displayed":intro.displayed_frames,"max_queue":queue_max,"hardware_verified":false}))
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
