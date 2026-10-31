extends SceneTree
const Receiver = preload("res://switch_adapter/saber_cam_receiver.gd")
const CameraInput = preload("res://switch_adapter/camera_input.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name); push_error(name)
func _initialize() -> void: call_deferred("exercise")
func exercise() -> void:
	var receiver = Receiver.new()
	var mdns_port := OS.get_environment("SABERCAM_TEST_MDNS_PORT").to_int()
	var break_path := OS.get_environment("SABERCAM_TEST_BREAK_FILE")
	var done_path := OS.get_environment("SABERCAM_TEST_DONE_FILE")
	check(mdns_port > 0 and not break_path.is_empty() and not done_path.is_empty(),"isolated test configuration")
	check(receiver.start({"local":"127.0.0.1","mdns":"127.0.0.1","port":mdns_port}).ok,"start automatic loopback discovery")
	var first := await wait_for_frame(receiver,"",15000)
	check(not first.is_empty(),"automatically discover and connect to the Swift phone")
	check(first.get("frame",{}).get("left",{}).get("position") == [0.2,0.6] and first.has("received"),"receive a fresh position after clock sync")
	if first.is_empty(): receiver.stop(); finish(); return
	check(first.frame.get("body_space",{}).get("head_height") == 0.1 and first.frame.get("body_space",{}).get("aspect") == 0.75,"face scale metadata survives Swift encoding and receiver validation")
	var consumer = CameraInput.new(); consumer.apply_validated_snapshot(first)
	var mapped: Variant = consumer.body_point("left",Time.get_ticks_msec())
	check(mapped != null and mapped.distance_to(Vector2(2.25,-1.5)) < 0.00001,"game consumer calibrates from the validated worker snapshot")
	var old_session: String = str(first.frame.session)
	var marker := FileAccess.open(break_path,FileAccess.WRITE)
	if marker == null: check(false,"signal phone restart"); receiver.stop(); finish(); return
	marker.store_string("restart"); marker.close()
	var second := await wait_for_frame(receiver,old_session,20000)
	check(not second.is_empty(),"automatically rediscover after the phone restarts")
	check(second.get("frame",{}).get("left",{}).get("position") == [0.2,0.6],"new session delivers fresh positions")
	if not second.is_empty():
		consumer.apply_validated_snapshot(second)
		mapped = consumer.body_point("left",Time.get_ticks_msec())
		check(mapped != null and mapped.distance_to(Vector2(2.25,-1.5)) < 0.00001,"reconnected phone establishes its own body coordinate space")
		marker = FileAccess.open(done_path,FileAccess.WRITE)
		if marker != null: marker.store_string("done"); marker.close()
	receiver.stop()
	check(receiver.status().state == "stopped","stop ends discovery and connection")
	finish()
func wait_for_frame(receiver, previous_session: String, timeout_ms: int) -> Dictionary:
	var deadline := Time.get_ticks_msec()+timeout_ms
	while Time.get_ticks_msec() < deadline:
		var packet: Dictionary = receiver.take_latest()
		if not packet.is_empty() and str(packet.frame.session) != previous_session: return packet
		await create_timer(0.03).timeout
	return {}
func finish() -> void:
	print("SABER_CAM_INTEROP_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
