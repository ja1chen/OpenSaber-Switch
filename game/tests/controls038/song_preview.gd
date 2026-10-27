extends SceneTree
class PreviewMenu extends Node:
	var song_preview := AudioStreamPlayer.new()
	var _startup_preview_ready := true
	var visible := true
	func _ready() -> void:
		song_preview.name = "song_prev";add_child(song_preview)
		var timer := Timer.new();timer.name = "stop_prev";timer.one_shot = true;song_preview.add_child(timer)
	func _preview_menu_visible() -> bool: return visible
var checks := 0
var failures: Array[String] = []
var max_frame_ms := 0.0
var actual := ""
func check(ok: bool, label: String) -> void:
	checks+=1
	if not ok: failures.append(label);push_error(label)
func _initialize() -> void:
	Engine.max_fps = 120
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--actual="): actual = arg.trim_prefix("--actual=")
	call_deferred("run")
func wait_worker(worker) -> void:
	var began := Time.get_ticks_msec()
	while (worker._thread != null or not worker._pending.is_empty()) and Time.get_ticks_msec()-began < 15000:
		var t := Time.get_ticks_usec();await process_frame
		max_frame_ms = maxf(max_frame_ms, (Time.get_ticks_usec()-t)/1000.0)
	check(worker._thread == null and worker._pending.is_empty(), "worker finishes within deadline")
func run() -> void:
	var menu := PreviewMenu.new();root.add_child(menu)
	var path := "res://switch_adapter/song_preview.gd"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--source="): path = arg.trim_prefix("--source=")
	var worker = load(path).new();menu.add_child(worker);worker.configure(menu)
	# Self-authored PCM fixture stays in the isolated host user directory.
	var wave := AudioStreamWAV.new();wave.format = AudioStreamWAV.FORMAT_16_BITS;wave.mix_rate = 48000;wave.stereo = true
	var data := PackedByteArray();data.resize(48000*4*3)
	for i in 48000*3:
		var sample := 12000 if i < 48000 else -8000
		data.encode_s16(i*4,sample);data.encode_s16(i*4+2,sample)
	wave.data=data;wave.save_to_wav("user://preview.wav")
	var begin := Time.get_ticks_usec();worker.request("user://preview.wav",1.5,0.2)
	check(Time.get_ticks_usec()-begin < 50000,"request does no synchronous decode")
	await wait_worker(worker)
	check(menu.song_preview.playing and menu.song_preview.stream is AudioStreamWAV,"prepared preview plays PCM")
	var clip = menu.song_preview.stream
	check(absf(clip.get_length()-0.2)<0.01,"duration remains correct")
	check(clip.data.decode_s16(1000)<-7000,"preview starts after the requested offset")
	menu.song_preview.stop();worker.request("user://preview.wav",1.5,0.2)
	check(worker.cache_hits==1 and menu.song_preview.stream==clip,"repeat selection reuses bounded clip")
	worker.request("user://preview.wav",0.0,2.0);await process_frame
	worker.request("user://preview.wav",1.8,0.1);await wait_worker(worker)
	check(absf(menu.song_preview.stream.get_length()-0.1)<0.01,"latest selection wins over in-flight work")
	worker.request("user://preview.wav",0.0,2.0);menu.visible=false;menu.song_preview.stop();await process_frame;await wait_worker(worker)
	check(not menu.song_preview.playing,"hidden menu cannot start stale audio")
	menu.visible=true;await process_frame
	worker.request("user://missing.ogg",0.0,15.0);await wait_worker(worker)
	check(not menu.song_preview.playing,"missing audio leaves menu usable")
	check(worker._cache_bytes<=worker.CACHE_BYTES and worker._order.size()<=2,"PCM cache is bounded")
	if not actual.is_empty():
		menu.song_preview.stop();max_frame_ms=0.0
		begin=Time.get_ticks_usec();worker.request(actual,43.5,15.0);await wait_worker(worker)
		check(menu.song_preview.playing and menu.song_preview.stream is AudioStreamWAV,"reported song preview completes")
		check(absf(menu.song_preview.stream.get_length()-15.0)<0.01,"reported preview duration preserved")
		check(max_frame_ms<200.0,"reported song keeps main loop responsive")
		print("ACTUAL_PREVIEW ",JSON.stringify({"elapsed_ms":(Time.get_ticks_usec()-begin)/1000.0,"max_frame_ms":max_frame_ms,"clip_bytes":menu.song_preview.stream.data.size()}))
	menu.song_preview.stop();menu.queue_free();await process_frame
	print("SONG_PREVIEW_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"max_frame_ms":max_frame_ms,"hardware_verified":false}))
	quit(0 if failures.is_empty() else 1)
