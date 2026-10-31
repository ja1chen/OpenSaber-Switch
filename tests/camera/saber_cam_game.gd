extends SceneTree
class FixtureMotion:
	extends Node
	var poses := {"left":Basis.IDENTITY,"right":Basis.IDENTITY}
	var revisions := {"left":1,"right":1}
	var requests: Array[String] = []
	func get_pose(side: String) -> Basis: return poses[side]
	func side_status(side: String) -> Dictionary: return {"ready":true,"revision":revisions[side],"status":"TEST"}
	func get_auto_tilt_frame(_side: String) -> Basis: return Basis.IDENTITY
	func request_recenter(side: String = "") -> Dictionary:
		requests.append(side)
		var completed: Array[String] = []
		for hand in ["left","right"]:
			if side == "" or hand == side:
				revisions[hand] += 1; poses[hand] = Basis.IDENTITY; completed.append(hand)
		return {"completed":completed,"blocked":{}}
	func stop_rumble(_side: String="") -> void: pass
	func set_haptics_paused(_value: bool) -> void: pass
	func set_motion_paused(_value: bool) -> void: pass
	func request_rumble(_side: String,_intensity: float,_duration: float) -> bool: return false
	func is_rumbling(_side: String) -> bool: return false
	func take_performance_status() -> Dictionary: return {}
class FixtureReceiver:
	extends RefCounted
	var phase := "stopped"
	var starts := 0
	var stops := 0
	var frames: Array[Dictionary] = []
	func status() -> Dictionary: return {"state":phase,"error":""}
	func start() -> Dictionary: starts += 1; phase = "waiting"; return {"ok":true}
	func take_latest() -> Dictionary:
		if frames.is_empty(): return {}
		return {"frame":frames.pop_front(),"received":Time.get_ticks_msec(),"transit_ms":0}
	func stop() -> void: stops += 1; phase = "stopped"
var checks := 0
var failures: Array[String] = []
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name); push_error(name)
func _initialize() -> void: call_deferred("exercise")
func packet(sequence: int, left: Variant, head: Variant = null) -> Dictionary:
	return {"version":3,"mode":"position","session":"phone-test","sequence":sequence,
		"state_time":100+sequence,"sent_at":Time.get_ticks_usec()/1000000.0,"left":left,"head":head}
func hand(x: float, y: float, identity: String = "one") -> Dictionary:
	return {"position":[x,y],"age_ms":25,"eligible":true,"continuity":identity}
func plus(pressed: bool) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new(); event.button_index = JOY_BUTTON_START; event.pressed = pressed
	return event
func exercise() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	await create_timer(3.0).timeout
	var bridge = game.get_node("SwitchAdapter")
	check(bridge.initialized,"real game bridge initialized")
	bridge._install_saber_cam()
	var original_receiver = bridge.saber_cam_receiver
	check(original_receiver.status().state == "stopped","discovery is disabled by default")
	check(game.settings_panel.get_node_or_null("ScrollContainer/VBox/SaberCamButton") == null,"Saber Cam is absent from settings")
	var source = FixtureReceiver.new()
	bridge.saber_cam_receiver = source
	var browser = bridge.home_browser
	game._startup_intro.finished = true
	game.gamestate = game.gamestate_mapselection; bridge.previous_state = game.gamestate
	await process_frame
	browser._refresh_saber_cam()
	await process_frame
	await process_frame
	check(browser.saber_cam_toggle.visible and browser.saber_cam_label.text == "Saber Cam" and browser.saber_cam_status_style.bg_color == browser.SABER_CAM_OFF,"Songs shows the disabled camera indicator")
	var switch_rect: Rect2 = browser.saber_cam_toggle.get_global_rect()
	check(switch_rect.position.x >= 1050 and switch_rect.end.x <= 1240 and switch_rect.position.y < 80 and switch_rect.size.x <= 150,"camera switch is compact and right-aligned")
	check(browser.saber_cam_toggle.get_theme_stylebox("normal") is StyleBoxEmpty and browser.saber_cam_toggle.get_theme_stylebox("hover") is StyleBoxEmpty and browser.saber_cam_toggle.get_theme_stylebox("pressed") is StyleBoxEmpty,"camera switch has no background or border in any pointer state")
	check(browser.saber_cam_status.get_theme_stylebox("panel") == browser.saber_cam_status_style,"shared TV theme does not replace the status dot")
	var label_rect: Rect2 = browser.saber_cam_label.get_global_rect()
	var indicator_rect: Rect2 = browser.saber_cam_status.get_global_rect()
	check(absf(indicator_rect.get_center().y - label_rect.get_center().y - 2.0) < 0.5 and browser.saber_cam_label.vertical_alignment == VERTICAL_ALIGNMENT_CENTER,"status dot is optically centered with the label")
	check(browser.handle_input(plus(true)) and source.starts == 1 and source.phase == "waiting","physical plus enables discovery")
	await process_frame
	check(browser.saber_cam_status_style.bg_color == browser.SABER_CAM_DISCONNECTED and browser.saber_cam_label.text == "Saber Cam","enabled but disconnected is red without changing the label")
	check(browser.saber_cam_label.get_global_rect() == label_rect and browser.saber_cam_status.get_global_rect() == indicator_rect,"enabling does not move the label or indicator")
	browser.handle_input(plus(true))
	check(source.starts == 1 and source.stops == 0,"holding plus does not repeat the toggle")
	browser.handle_input(plus(false)); source.phase = "connected"; browser._refresh_saber_cam()
	await process_frame
	check(browser.saber_cam_status_style.bg_color == browser.SABER_CAM_CONNECTED,"connected indicator is green")
	check(browser.saber_cam_label.get_global_rect() == label_rect and browser.saber_cam_status.get_global_rect() == indicator_rect,"connecting does not move the label or indicator")
	browser.handle_input(plus(true)); browser.handle_input(plus(false))
	check(source.phase == "stopped" and source.stops == 1 and browser.saber_cam_status_style.bg_color == browser.SABER_CAM_OFF,"next plus stops the camera and shows gray")
	var key := InputEventKey.new(); key.physical_keycode = KEY_P; key.pressed = true
	check(browser.handle_input(key) and source.starts == 2,"desktop P uses the same camera shortcut")
	key.pressed = false; browser.handle_input(key)
	key.pressed = true; browser.handle_input(key)
	key.pressed = false; browser.handle_input(key)
	check(source.phase == "stopped" and source.stops == 2,"desktop P also turns the camera off")
	game.menu.delete_button.text = "Sure?"
	browser.handle_input(plus(true)); browser.handle_input(plus(false))
	check(source.starts == 2,"plus cannot change the camera behind a confirmation")
	game.menu.delete_button.text = "Y  Delete"
	game._settings_button(); await process_frame; browser._refresh_saber_cam()
	check(not browser.saber_cam_toggle.visible,"camera switch is not shown on Settings")
	check(not browser.handle_input(plus(true)) and source.starts == 2,"plus in Settings does not toggle the camera")
	browser.handle_input(plus(false))
	original_receiver.stop()
	var motion = FixtureMotion.new(); bridge.motion = motion
	game.gamestate = game.gamestate_playing; bridge.previous_state = game.gamestate
	source.phase = "waiting"
	bridge._physics_process(1.0/60.0)
	check(bridge.control_mode == "dynamic","searching without a connection uses Dynamic")
	source.phase = "connected"
	game.left_controller.position = Vector3(0.8,1.8,0.4) # Stale Dynamic position before song-start recenter.
	bridge._request_recenter()
	for i in 4: bridge._physics_process(1.0/60.0)
	check(bridge.control_mode == "camera","connected phone automatically selects camera positioning")
	var fixed_before: Vector3 = game.left_controller.position
	check(fixed_before.distance_to(Vector3(-0.3,1.05,0.05)) < 0.001 and bridge.phone_position.left == null,"song-start recenter uses the fixed origin until a wrist is observed")
	var basis_before: Basis = game.left_controller.basis
	motion.poses.left = Basis(Vector3.FORWARD,0.65); bridge._physics_process(1.0/60.0)
	check(game.left_controller.position.distance_to(fixed_before) < 0.0001 and not game.left_controller.basis.is_equal_approx(basis_before),"without a wrist, connected controller rotates around its fixed original position")
	check(absf(game.left_controller.position.z - 0.05) < 0.0001,"camera mode starts at the fixed original depth")
	check(game.left_controller.get_meta("switch_pose_valid",false),"native controller is active before camera frames")
	source.frames.append(packet(1,hand(0.2,0.6),{"position":[0.3,0.7],"age_ms":25}))
	bridge._physics_process(1.0/60.0)
	check(not game.left_controller.get_meta("switch_pose_valid",true),"first camera position seeds a fresh sweep")
	check(absf(game.left_controller.position.x-0.66)<0.01,"camera supplies mirrored grip position")
	check(absf(game.left_controller.position.z-0.05)<0.001,"camera plane retains the fixed original depth")
	check(absf(game.get_node("XROrigin3D/XRCamera3D").position.x-0.44)<0.01,"camera supplies head position")
	check(game.left_controller.get_meta("switch_virtual_arm",false),"camera proxy is not scored as real arm distance")
	motion.poses.right = Basis(Vector3.FORWARD,0.7); bridge._physics_process(1.0/60.0)
	var right_before: Vector3 = game.right_controller.position
	bridge._request_recenter("right",true); bridge._physics_process(1.0/60.0)
	check(game.right_controller.position.distance_to(right_before) < 0.0001,"connected recenter retains position even before that wrist is detected")
	for i in 3: bridge._physics_process(1.0/60.0)
	check(game.left_controller.get_meta("switch_pose_valid",false),"controller hits recover after camera acquisition")
	check(game.left_controller.get_meta("switch_input_motion",false),"camera translation can drive a cut without requiring controller rotation")
	var neutral_before: int = motion.revisions.left
	motion.requests.clear()
	bridge._center_game_position(); bridge._physics_process(1.0/60.0)
	var view: Vector3 = game.get_node("XROrigin3D/XRCamera3D").position
	check(view.distance_to(Vector3(0,1.45,2.3)) < 0.001,"position center anchors the current head")
	check(absf(game.left_controller.position.x-0.22)<0.01,"position center moves head and wrist in the same space")
	check(motion.revisions.left == neutral_before and motion.requests.is_empty(),"position center does not recenter controller orientation")
	check(not game.left_controller.get_meta("switch_pose_valid",true),"position center clears the old collision sweep")
	for i in 3: bridge._physics_process(1.0/60.0)
	var held: Vector3 = game.left_controller.position
	motion.poses.left = Basis(Vector3.FORWARD,0.8)
	bridge._physics_process(1.0/60.0)
	var before_basis: Basis = game.left_controller.transform.basis
	var before_position: Vector3 = game.left_controller.position
	var result: Dictionary = bridge._request_recenter("left",true)
	bridge._physics_process(1.0/60.0)
	check("left" in result.completed and motion.revisions.left == neutral_before+1,"manual L recenters the left controller immediately")
	check(not game.left_controller.transform.basis.is_equal_approx(before_basis),"manual L changes orientation")
	check(game.left_controller.position.distance_to(before_position) < 0.0001,"connected phone keeps all three displayed position components during recenter")
	for i in 3: bridge._physics_process(1.0/60.0)
	source.frames.append(packet(2,null))
	bridge._physics_process(1.0/60.0)
	check(game.left_controller.position.distance_to(held) < 0.0001,"missing wrist retains the last phone position")
	motion.poses.left = Basis(Vector3.FORWARD,0.4); bridge._physics_process(1.0/60.0)
	check(game.left_controller.get_meta("switch_pose_valid",false),"missing wrist does not disable controller cuts")
	source.frames.append(packet(3,hand(0.7,0.3,"two"),{"position":[0.4,0.7],"age_ms":25}))
	bridge._physics_process(1.0/60.0)
	check(not game.left_controller.get_meta("switch_pose_valid",true),"wrist reacquisition cannot create a teleport sweep")
	for i in 3: bridge._physics_process(1.0/60.0)
	check(game.left_controller.get_meta("switch_pose_valid",false),"hits recover after reacquisition")
	var held_view: Vector3 = game.get_node("XROrigin3D/XRCamera3D").position
	source.frames.append(packet(4,hand(0.7,0.3,"two")))
	for i in 4: bridge._physics_process(1.0/60.0)
	check(absf(held_view.x)>0.1 and game.get_node("XROrigin3D/XRCamera3D").position.distance_to(held_view)<0.001,"a missing head holds the last camera position instead of drifting to the joystick origin")
	bridge._center_game_position()
	check(bridge.position_center_pending and bridge.body_x == 0 and bridge.body_y == 0,"missing head centers the display immediately and requests the next point")
	source.frames.append(packet(5,hand(0.7,0.3,"two"),{"position":[0.4,0.6],"age_ms":25})); bridge._physics_process(1.0/60.0)
	check(not bridge.position_center_pending and absf(bridge.body_x) < 0.001 and absf(bridge.body_y) < 0.001,"first returning head point becomes the position reference")
	source.phase = "waiting"
	var requests_before_disconnect: int = motion.requests.size()
	bridge._physics_process(1.0/60.0)
	check(bridge.control_mode == "dynamic" and bridge.phone_position.left == null and bridge.phone_depth.left == null,"disconnect immediately returns to Dynamic and clears the held phone position")
	check(motion.requests.size() == requests_before_disconnect and not game.left_controller.get_meta("switch_pose_valid",true),"automatic switching preserves IMU reference and invalidates the old sweep")
	for i in 3: bridge._physics_process(1.0/60.0)
	var dynamic_before: Vector3 = game.left_controller.position
	motion.poses.left = Basis(Vector3.FORWARD,1.1); bridge._physics_process(1.0/60.0)
	check(game.left_controller.position.distance_to(dynamic_before) > 0.005,"Dynamic follows controller pose again without a manual recenter")
	source.phase = "stopped"; bridge._physics_process(1.0/60.0)
	check(bridge.phone_position.left == null,"stopping camera clears its held positions")
	bridge.body_x = 0.6; bridge.body_y = -0.3; bridge._center_game_position()
	check(bridge.body_x == 0 and bridge.body_y == 0 and bridge.position_origin == Vector2.ZERO,"position center resets virtual body without a phone")
	source.phase = "connected"; motion.poses.left = Basis(Vector3.FORWARD,0.5); motion.poses.right = Basis(Vector3.FORWARD,-0.4)
	bridge._physics_process(1.0/60.0)
	check(bridge.control_mode == "camera" and bridge.phone_position.left == null,"reconnection waits for fresh points instead of reusing a stale wrist")
	var left_before: Vector3 = game.left_controller.position
	var right_before_auto: Vector3 = game.right_controller.position
	bridge._request_recenter(); bridge._physics_process(1.0/60.0)
	check(game.left_controller.position.distance_to(left_before) < 0.0001 and game.right_controller.position.distance_to(right_before_auto) < 0.0001,"automatic recenter also preserves both positions while connected")
	check(bridge.phone_position.left == null and bridge.phone_position.right == null,"automatic recenter does not mistake a virtual position for a camera observation")
	print("SABER_CAM_GAME_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free(); motion.queue_free(); quit(0 if failures.is_empty() else 1)
