extends SceneTree
## Exercises the real startup video and its bounded timing capture. The result
## is a host fixture, not a Switch performance or physical display measurement.
var failures: Array[String] = []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func _initialize() -> void:
	Engine.max_fps = 60
	create_timer(40.0).timeout.connect(func(): push_error("INTRO_PROBE_TIMEOUT"); quit(2))
	run.call_deferred()

func run() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	var intro = game._startup_intro
	while not intro.finished: await process_frame
	check(intro.report.get("success",false), "the diagnostic candidate completes the real clip")
	var path := "user://OpenSaber/Diagnostics/intro-latest.json"
	check(FileAccess.file_exists(path), "a compact timing record is written after playback")
	var contents := FileAccess.get_file_as_string(path)
	var data: Variant = JSON.parse_string(contents)
	if not data is Dictionary:
		check(false, "the timing record is valid JSON")
	else:
		var version := str(data.get("version",""))
		check(data.get("schema")==1 and (version.ends_with("-vdiag1") or version.ends_with("-vopt1")), "only the isolated diagnostic or optimization candidate enables collection")
		check(data.get("source")=="host_fixture" and data.get("success",false), "host results are not mislabeled as Switch data")
		check((data.clip.width==896 and data.clip.height==880 and data.clip.fps==24) if version.ends_with("-vdiag1") else (data.clip.width==448 and data.clip.height==440 and data.clip.fps==20), "clip dimensions and rate match the candidate")
		check(data.clip.frames_displayed>=60, "the clip still displays moving frames")
		if version.ends_with("-vopt1"):
			check(data.workload_before.covers_paused and data.workload_after.covers_paused and data.workload_before.covers_queued==data.workload_after.covers_queued, "diagnostic confirms cover loading stays paused during the clip")
		check(data.update.size()>60 and data.decode.size()>60, "per-frame updates and decode durations were captured")
		check(data.render.size()<=1200 and data.update.size()<=1200 and data.decode.size()<=1200, "capture stays bounded")
		check(data.dropped.render==0 and data.dropped.update==0 and data.dropped.decode==0, "the short clip fits within the capture budget")
		var ordered := true
		var last_time := -1
		for row: Array in data.update:
			if row.size()!=10 or int(row[0])<last_time or int(row[5])<0: ordered=false
			last_time=int(row[0])
		check(ordered, "frame times are ordered and texture upload times are nonnegative")
		var decodes_valid := true
		for row: Array in data.decode:
			if row.size()!=5 or int(row[0])<0 or int(row[0])>=ceili(data.clip.duration_s*data.clip.fps) or int(row[2])<int(row[1]) or int(row[3])<=0 or not row[4]: decodes_valid=false
		check(decodes_valid, "decoded image timings and frame indices are valid")
		check(not contents.contains("gyro_native") and not contents.contains("accel_native") and not contents.contains("raw_audio"), "the record excludes motion and media samples")
		if DisplayServer.get_name()!="headless": check(data.render.size()>60, "render callbacks are captured on a graphical display")
	print("INTRO_PROBE_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
