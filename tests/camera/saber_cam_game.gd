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
func scaled_packet(sequence: int, height: float, left: float = 1.5, right: float = -1.5, shift: float = 0.0) -> Dictionary:
	var value := packet(sequence,hand(0.5+height*(0.25+left+shift)/0.75,0.5-height*0.5),
		{"position":[0.5+height*(0.25+shift)/0.75,0.5+height*1.5],"age_ms":25})
	value.right = hand(0.5+height*(0.25+right+shift)/0.75,0.5-height*0.5,"right")
	value.body_space = {"aspect":0.75,"epoch":1,"head_height":height,"age_ms":25,"continuity":"head/1"}
	return value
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
	var first_head_x: float = game.get_node("XROrigin3D/XRCamera3D").position.x
	check(first_head_x > 0.0 and first_head_x <= bridge.CAMERA_HEAD_MAX_SPEED/60.0,"new head target starts a bounded view movement")
	for i in 45: bridge._physics_process(1.0/60.0)
	check(absf(game.get_node("XROrigin3D/XRCamera3D").position.x-0.44)<0.01,"camera converges to the measured head position")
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
	for i in 30: bridge._physics_process(1.0/60.0)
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
	# Position-only phone updates must never rotate the physical controller pose.
	# Perspective can change the on-screen blade angle even with an invariant 3D basis.
	var camera: Camera3D = game.get_node("XROrigin3D/XRCamera3D")
	bridge.position_origin = Vector2.ZERO
	motion.poses.left = Basis(Vector3.RIGHT,0.75)*Basis(Vector3.FORWARD,0.35)
	source.frames.append(packet(6,hand(0.5,0.55),{"position":[0.5,0.55],"age_ms":25}))
	for i in 45: bridge._physics_process(1.0/60.0)
	var fixed_blade_basis: Basis = game.left_saber.global_basis
	var fixed_controller_basis: Basis = game.left_controller.global_basis
	var fixed_camera_basis: Basis = camera.global_basis
	var fixed_revision: int = motion.revisions.left
	var fixed_requests: int = motion.requests.size()
	var before_hilt: Vector3 = game.left_controller.global_position
	var before_tip: Vector3 = before_hilt+fixed_blade_basis.y.normalized()*0.8
	var screen_before: Vector2 = (camera.unproject_position(before_tip)-camera.unproject_position(before_hilt)).normalized()
	var previous_view: Vector3 = camera.position
	source.frames.append(packet(7,hand(0.9,0.2,"relocated"),{"position":[0.1,0.9],"age_ms":25}))
	bridge._physics_process(1.0/60.0)
	check(camera.position.distance_to(previous_view) <= bridge.CAMERA_HEAD_MAX_SPEED/60.0+0.00001,"a large head jump cannot teleport the view in one physics frame")
	check(game.left_controller.global_basis.is_equal_approx(fixed_controller_basis) and game.left_saber.global_basis.is_equal_approx(fixed_blade_basis),"wrist and head jumps do not change controller or blade world orientation")
	check(camera.global_basis.is_equal_approx(fixed_camera_basis),"head position translates the view without rotating it")
	check(motion.revisions.left == fixed_revision and motion.requests.size() == fixed_requests,"camera relocation cannot recenter the IMU")
	check(not game.left_controller.get_meta("switch_pose_valid",true),"relocated wrist still clears teleport collision history")
	for i in 90: bridge._physics_process(1.0/60.0)
	var after_hilt: Vector3 = game.left_controller.global_position
	var after_tip: Vector3 = after_hilt+game.left_saber.global_basis.y.normalized()*0.8
	var screen_after: Vector2 = (camera.unproject_position(after_tip)-camera.unproject_position(after_hilt)).normalized()
	check(game.left_saber.global_basis.is_equal_approx(fixed_blade_basis) and absf(screen_before.angle_to(screen_after)) > 0.01,"perspective alone can change the screen angle while blade world orientation stays fixed")
	check(game.left_controller.get_meta("switch_pose_valid",false),"normal cuts resume after the relocated wrist is accepted")
	bridge._center_game_position()
	check(camera.position.distance_to(Vector3(0,1.45,2.3)) < 0.00001,"explicit X centering bypasses view smoothing immediately")
	# Check smoothing at different physics rates, independent of the phone cadence.
	for fps in [30.0,60.0,120.0]:
		bridge.position_origin = Vector2.ZERO; bridge.position_center_pending = false
		bridge.body_x = 0.0; bridge.body_y = 0.0
		var raw_energy := 0.0; var view_energy := 0.0; var peak_step := 0.0
		var previous := Vector2.ZERO
		for i in 120:
			var noise := 0.004 if i%2 == 0 else -0.004
			bridge._update_camera_body(Vector2(noise*2.2,-noise*1.3),1.0/fps)
			var displayed := Vector2(bridge.body_x,bridge.body_y)
			peak_step = maxf(peak_step,displayed.distance_to(previous)); previous = displayed
			if i >= 20:
				raw_energy += Vector2(noise*2.2,-noise*1.3).length_squared()
				view_energy += displayed.length_squared()
		check(view_energy < raw_energy*0.15 and peak_step <= bridge.CAMERA_HEAD_MAX_SPEED/fps,"view suppresses stationary head noise at "+str(fps)+" Hz")
	# Actual game mapping: use a body shape, then project it near/far about the
	# optical center. Wrist separation is allowed to change independently.
	bridge.body_x = 0; bridge.body_y = 0
	bridge.position_origin = Vector2.ZERO; bridge.position_center_pending = false
	var reference_arm = load("res://switch_adapter/virtual_arm_model.gd").new()
	var natural_left: Vector3 = reference_arm.sample("left",Basis.IDENTITY,1,true,1.0/60,"shoulder").transform.origin
	var natural_right: Vector3 = reference_arm.sample("right",Basis.IDENTITY,1,true,1.0/60,"shoulder").transform.origin
	for index in 3:
		var height: float = [0.16,0.08,0.2][index]
		source.frames.append(scaled_packet(8+index,height))
		for i in 3: bridge._physics_process(1.0/60)
		check(game.left_controller.position.distance_to(natural_left) < 0.00001 and game.right_controller.position.distance_to(natural_right) < 0.00001,"head-relative natural grip spacing matches default at distance "+str(index))
		check(absf(bridge.body_x) < 0.00001 and absf(bridge.body_y) < 0.00001,"walking nearer/farther does not displace the view")
		check(game.left_saber.global_basis.is_equal_approx(fixed_blade_basis),"distance normalization does not rotate the blade")
	source.frames.append(scaled_packet(11,0.12,0.3,-0.3)); bridge._physics_process(1.0/60)
	check(absf(game.left_controller.position.x+0.06) < 0.00001 and absf(game.right_controller.position.x-0.06) < 0.00001,"hands can come together without rescaling them apart")
	source.frames.append(scaled_packet(12,0.12,-0.8,0.8)); bridge._physics_process(1.0/60)
	check(game.left_controller.position.x > 0.15 and game.right_controller.position.x < -0.15,"hands can cross without forcing left/right screen slots")
	var missing_face := scaled_packet(13,0.12,2.0); missing_face.head = null
	missing_face.body_space = {"aspect":0.75,"epoch":1}
	source.frames.append(missing_face)
	for i in 3: bridge._physics_process(1.0/60)
	check(absf(game.left_controller.position.x+0.4) < 0.00001 and game.left_controller.get_meta("switch_pose_valid",false),"missing face freezes scale while wrists and IMU keep working")
	source.frames.append(scaled_packet(14,0.12,1.5,-1.5,0.5))
	bridge._physics_process(1.0/60); bridge._center_game_position(); bridge._physics_process(1.0/60)
	check(absf(bridge.body_x) < 0.00001 and absf(bridge.body_y) < 0.00001,"X immediately recenters a body-scaled head")
	check(game.left_controller.position.distance_to(natural_left) < 0.00001 and game.right_controller.position.distance_to(natural_right) < 0.00001,"X applies the same translation to both normalized wrists without changing span")
	check(game.left_saber.global_basis.is_equal_approx(fixed_blade_basis) and motion.revisions.left == fixed_revision,"normalization and X leave six-axis orientation intact")
	var uncalibrated := scaled_packet(15,0.12); uncalibrated.body_space = {"aspect":0.75,"epoch":2}; uncalibrated.head = null
	source.frames.append(uncalibrated)
	for i in 3: bridge._physics_process(1.0/60)
	check(game.left_controller.get_meta("switch_pose_valid",false) and bridge.phone_position.left != null,"new geometry without a face uses image coordinates and keeps the controller active")
	var fallback_position: Vector3 = game.left_controller.position
	var moving_uncalibrated := scaled_packet(16,0.12); moving_uncalibrated.body_space = {"aspect":0.75,"epoch":2}; moving_uncalibrated.head = null
	moving_uncalibrated.left.position[0] += 0.1; moving_uncalibrated.left.eligible = false
	source.frames.append(moving_uncalibrated); bridge._physics_process(1.0/60)
	check(game.left_controller.position.distance_to(fallback_position)>0.05,"uncalibrated phone position moves even when the legacy eligibility flag is false")
	bridge._center_game_position()
	source.frames.append(packet(17,hand(0.6,0.4),{"position":[0.4,0.6],"age_ms":25}))
	bridge._physics_process(1.0/60)
	check(not bridge.position_center_pending and absf(bridge.body_x) < 0.00001 and absf(bridge.body_y) < 0.00001,"a new coordinate space does not discard a pending explicit X recenter")
	print("SABER_CAM_GAME_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free(); motion.queue_free(); quit(0 if failures.is_empty() else 1)
