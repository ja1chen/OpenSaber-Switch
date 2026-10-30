extends SceneTree
const CameraInput = preload("res://switch_adapter/camera_input.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name)
func _initialize() -> void:
	call_deferred("exercise")
func exercise() -> void:
	var game=load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(3.0).timeout
	var bridge=game.get_node("SwitchAdapter")
	bridge.camera_visual_mode = true
	check(bridge.initialized,"game bridge initialized")
	bridge.camera_input=CameraInput.new()
	check(bridge.camera_input.start(0)==OK,"bind isolated ephemeral test port")
	var sender=PacketPeerUDP.new()
	check(sender.set_dest_address("127.0.0.1",bridge.camera_input.socket.get_local_port())==OK,"udp destination")
	var packet={"version":2,"session":"integration","sequence":1,"state_time":10,"sent_at":Time.get_unix_time_from_system(),
		"left":{"position":[0.2,0.7],"direction":[0,1],"age_ms":50,"eligible":true,"continuity":"1/1"},
		"right":{"position":[0.8,0.4],"direction":[0,1],"age_ms":50,"eligible":true,"continuity":"2/1"}}
	check(sender.put_packet(JSON.stringify(packet).to_utf8_buffer())==OK,"send UDP packet")
	for _i in range(3):
		if bridge.camera_input.socket.get_available_packet_count()>0: break
		await process_frame
	bridge._camera_physics(1.0/60.0);bridge._camera_physics(1.0/60.0)
	check(bridge.camera_input.frame.get("session")=="integration","receive current protocol packet")
	check(game.left_controller.position.x>0.3,"left position applied")
	check(game.right_controller.position.x< -0.3,"right position applied")
	check(game.left_controller.get_meta("switch_pose_valid",false),"live hand enables pose")
	await create_timer(0.13).timeout
	bridge._camera_physics(1.0/60.0)
	check(not game.left_controller.get_meta("switch_pose_valid",true),"timeout disables pose")
	print("CAMERA_INTEGRATION_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free();quit(0 if failures.is_empty() else 1)
