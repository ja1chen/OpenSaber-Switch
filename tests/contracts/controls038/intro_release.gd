extends SceneTree
## The ordinary release must not collect or replace an existing diagnostic.
var failures: Array[String] = []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func _initialize() -> void:
	Engine.max_fps = 60
	create_timer(40.0).timeout.connect(func(): push_error("INTRO_RELEASE_TIMEOUT"); quit(2))
	run.call_deferred()

func run() -> void:
	var path := "user://OpenSaber/Diagnostics/intro-latest.json"
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var marker := "preexisting diagnostic: do not overwrite\n"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(marker)
	file.close()
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	var intro = game._startup_intro
	check(intro._probe==null, "the ordinary release does not enable video tracing")
	while not intro.finished: await process_frame
	check(intro.report.get("success",false), "the ordinary release completes the clip")
	check(intro._fps==20 and intro._source_size==Vector2(448,440), "release uses the tested frame resource")
	check(FileAccess.get_file_as_string(path)==marker, "the existing diagnostic remains unchanged")
	check(not intro._worker.is_started() and intro._decode_queue.is_empty(), "worker and queued images are released")
	print("INTRO_RELEASE_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
