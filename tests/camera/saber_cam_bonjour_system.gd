extends SceneTree
const Discovery = preload("res://switch_adapter/saber_cam_discovery.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name); push_error(name)
func _initialize() -> void: call_deferred("exercise")
func exercise() -> void:
	# The runner registers a test service on macOS loopback only. This test
	# asks the local system Bonjour responder and never opens a TCP connection.
	var probe = Discovery.new("127.0.0.1","127.0.0.1",5353,true)
	check(probe.open() == OK,"open loopback DNS query socket")
	var candidates: Array = []
	var deadline := Time.get_ticks_msec()+9000
	while candidates.is_empty() and Time.get_ticks_msec() < deadline:
		candidates = probe.poll(Time.get_ticks_msec())
		if candidates.is_empty(): await create_timer(0.05).timeout
	var expected_port := OS.get_environment("SABERCAM_BONJOUR_PORT").to_int()
	var found := false
	for candidate in candidates:
		if expected_port > 0 and candidate.port == expected_port: found = true
	check(found,"parse a service registered with the system Bonjour responder")
	probe.close()
	print("SABER_CAM_BONJOUR_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
