extends Node
## Original scenes, state machine, map reader and scoring are the game.
## This bridge replaces VR input/presentation, not the game with a separate demo.
const Motion = preload("res://switch_adapter/game_motion_input.gd")
const CameraInput = preload("res://switch_adapter/camera_input.gd")
const CameraMotionInput = preload("res://switch_adapter/camera_motion_input.gd")
const SaberCamReceiver = preload("res://switch_adapter/saber_cam_receiver.gd")
var saber_cam_receiver
var phone_input = CameraInput.new()
var phone_position := {"left": null, "right": null}
var phone_depth := {"left": null, "right": null}
var phone_position_live := {"left": false, "right": false}
var phone_position_ids := {"left": "", "right": ""}
var phone_reset := {"left": false, "right": false}
var phone_was_active := false
var camera_motion = CameraMotionInput.new()
var camera_visual_mode := false
var camera_input = null
var camera_valid := {"left": false, "right": false}
var camera_continuity := {"left": "", "right": ""}
var camera_position_continuity := {"left": "", "right": ""}
var camera_position_live := {"left": false, "right": false}
var camera_metrics_elapsed := 0.0
var camera_metrics_frames := 0
var camera_metrics_max_delta := 0.0
var game: BeepSaber_Game
var motion: Node
var layer := CanvasLayer.new()
var hint := Label.new()
var gameplay_hud := Control.new()
var hud_score := Label.new()
var hud_combo := Label.new()
var hud_accuracy := Label.new()
var song_title_fonts = preload("res://switch_adapter/song_title_fonts.gd").new()
var feedback := Label.new()
var control_status := Label.new()
var control_status_until_msec := 0
var motion_save_label := Label.new()
var keyboard_purpose := Label.new()
var flash := ColorRect.new()
var panels: Array = []
var menu_controls: Array[Control] = []
var previous_state: GameState
var ready_frames := {"left": 0, "right": 0}
const VirtualArmModel = preload("res://switch_adapter/virtual_arm_model.gd")
var virtual_arm = VirtualArmModel.new()
var virtual_arm_mode := "shoulder" # Original mathematical arm mode stays unchanged.
var control_mode := "dynamic"
const ShoulderCompensation = preload("res://switch_adapter/bounded_shoulder_compensation.gd")
const RotationCutGuard = preload("res://switch_adapter/rotation_only_cut_guard.gd")
var shoulder_compensation = ShoulderCompensation.new()
var rotation_history: Dictionary = {}
var position_center_down := false
var recenter_mode_down := false
var recenter_direction := "forward"
const RECENTER_DIRECTIONS := ["forward","diagonal","up","auto","down"]
var recenter_pressed := {"left":false,"right":false}
var _spin_target: SpinBox
var _spin_direction := 0
var _spin_repeat_wait := 0.0
var tv_style = preload("res://switch_adapter/tv_style.gd").new()
var home_browser = preload("res://switch_adapter/home_browser.gd").new()
var result_actions := HBoxContainer.new()
var result_repeat := Button.new()
var result_menu := Button.new()
var virtual_elbow_compensation := true

var revisions := {"left": -1, "right": -1}
var last_feedback_msec := 0
var feedback_until_msec := 0
var _start_retry_reason := ""
var _start_retry_until_msec := 0
var _start_override_until_msec := 0
var timing_diagnostics = preload("res://switch_adapter/timing_diagnostics.gd").new()
var runtime_performance = preload("res://switch_adapter/runtime_performance.gd").new()
var diagnostic := false
var frame_count := 0
var frame_sum := 0.0
var frame_max := 0.0
var last_frame_usec := 0
var diagnostic_time := 0.0
var audio_log_elapsed := 5.0
var frame_text := ""
var body_x := 0.0
var body_y := 0.0
const CAMERA_DEFAULT_DEPTH := 1.0
const FORWARD_MOVE_SPEED := 1.0
var camera_space_identity := ""
var position_origin := Vector2.ZERO
var position_center_pending := false
var initialized := false
var catalog_button: Button
var catalog_panel: BeatSaverPanel
var source_canvas: OQ_UI2DCanvas
var catalog_canvas: OQ_UI2DCanvas
var online_keyboard: OQ_UI2DKeyboard
var upload_button: Button
var lan_panel: Panel

func _enter_tree() -> void:
	process_physics_priority = -90
	_bind("ui_accept", KEY_ENTER, JOY_BUTTON_B) # NX maps physical Nintendo A to Godot B.
	_bind("ui_cancel", KEY_ESCAPE, JOY_BUTTON_A)
	_bind("ui_up", KEY_UP, JOY_BUTTON_DPAD_UP)
	_bind("ui_down", KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
	_bind("ui_left", KEY_LEFT, JOY_BUTTON_DPAD_LEFT)
	_bind("ui_right", KEY_RIGHT, JOY_BUTTON_DPAD_RIGHT)
	_bind_ui_stick("ui_up", JOY_AXIS_LEFT_Y, -1.0)
	_bind_ui_stick("ui_down", JOY_AXIS_LEFT_Y, 1.0)
	_bind_ui_stick("ui_left", JOY_AXIS_LEFT_X, -1.0)
	_bind_ui_stick("ui_right", JOY_AXIS_LEFT_X, 1.0)
	_bind("switch_left_recenter", KEY_Q, JOY_BUTTON_LEFT_SHOULDER)
	_bind("switch_right_recenter", KEY_E, JOY_BUTTON_RIGHT_SHOULDER)
	_bind("switch_pause", KEY_P, JOY_BUTTON_START)
	_bind("switch_diagnostics", KEY_F3, JOY_BUTTON_BACK)
	_bind("switch_center_position", KEY_G, JOY_BUTTON_Y) # Physical Nintendo X -> Godot Y.
	_bind("switch_recenter_direction", KEY_Y, JOY_BUTTON_X) # Physical Nintendo Y -> Godot X.
	_bind("switch_move_forward", KEY_W, JOY_BUTTON_DPAD_UP)
	_bind("switch_move_backward", KEY_S, JOY_BUTTON_DPAD_DOWN)
	_bind_trigger("switch_left_recenter", JOY_AXIS_TRIGGER_LEFT)
	_bind_trigger("switch_right_recenter", JOY_AXIS_TRIGGER_RIGHT)
	for obsolete in ["switch_pose_source","switch_left_sheath","switch_right_sheath","switch_control_mode"]:
		if InputMap.has_action(obsolete): InputMap.erase_action(obsolete)

func _bind(action: String, key: Key, button: JoyButton) -> void:
	if not InputMap.has_action(action): InputMap.add_action(action)
	InputMap.action_erase_events(action)
	var k := InputEventKey.new()
	k.physical_keycode = key
	InputMap.action_add_event(action,k)
	var b := InputEventJoypadButton.new()
	b.button_index = button
	InputMap.action_add_event(action,b)

func _bind_ui_stick(action: String, axis: JoyAxis, direction: float) -> void:
	InputMap.action_set_deadzone(action, 0.65)
	var stick := InputEventJoypadMotion.new()
	stick.axis = axis
	stick.axis_value = direction
	InputMap.action_add_event(action, stick)

func _bind_trigger(action: String, axis: JoyAxis) -> void:
	InputMap.action_set_deadzone(action,0.5)
	var trigger := InputEventJoypadMotion.new()
	trigger.axis = axis
	trigger.axis_value = 1.0
	InputMap.action_add_event(action,trigger)

func _ready() -> void:
	if OS.has_feature("macos") and "--camera" in OS.get_cmdline_user_args():
		camera_visual_mode = "--camera-visual" in OS.get_cmdline_user_args()
		if not camera_visual_mode and camera_motion.start() != OK:
			push_error("Joy-Con input could not bind to localhost:26779")
		camera_input = CameraInput.new()
		if camera_input.start() != OK:
			push_warning("Camera position input unavailable; Joy-Con input remains active")
	game = get_parent() as BeepSaber_Game
	add_to_group("switch_feedback")
	motion = Motion.new()
	add_child(motion)
	motion.set_gyro_pose_enabled(true)
	motion.set_auto_tilt_enabled(recenter_direction == "auto")
	add_child(tv_style)
	add_child(home_browser)
	layer.hide()
	add_child(layer)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flash.size = Vector2(1280,720)
	flash.color = Color(0,0,0,0)
	layer.add_child(flash)
	gameplay_hud.name = "GameplayHUD"
	gameplay_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(gameplay_hud)
	for item in [[hud_score,Rect2(28,24,280,42),30],[hud_combo,Rect2(28,70,240,72),24],[hud_accuracy,Rect2(1020,24,232,76),26]]:
		var label: Label = item[0]
		label.position = item[1].position
		label.size = item[1].size
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size",item[2])
		label.add_theme_color_override("font_outline_color",Color.BLACK)
		label.add_theme_constant_override("outline_size",5)
		gameplay_hud.add_child(label)
	hud_accuracy.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	gameplay_hud.hide()
	hint.hide() # Never flash the bottom control guide during startup or menus.
	hint.position = Vector2(20,590)
	hint.size = Vector2(1240,125)
	hint.clip_text = true
	hint.add_theme_font_size_override("font_size",18)
	hint.add_theme_color_override("font_outline_color",Color.BLACK)
	hint.add_theme_constant_override("outline_size",5)
	layer.add_child(hint)
	feedback.position = Vector2(140,102)
	feedback.size = Vector2(1000,54)
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	feedback.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	feedback.z_index = 120
	feedback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	feedback.add_theme_font_size_override("font_size",28)
	feedback.add_theme_color_override("font_outline_color",Color.BLACK)
	feedback.add_theme_constant_override("outline_size",4)
	var feedback_box := StyleBoxFlat.new()
	feedback_box.bg_color = Color("0b1119")
	feedback_box.border_color = Color("8292a5")
	feedback_box.set_border_width_all(2)
	feedback_box.set_corner_radius_all(8)
	feedback.add_theme_stylebox_override("normal", feedback_box)
	layer.add_child(feedback)
	control_status.position = Vector2(20,80)
	control_status.size = Vector2(1240,36)
	control_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	control_status.add_theme_font_size_override("font_size",22)
	control_status.add_theme_color_override("font_outline_color",Color.BLACK)
	control_status.add_theme_constant_override("outline_size",5)
	control_status.hide()
	layer.add_child(control_status)
	motion_save_label.name = "MotionSaveStatus"
	motion_save_label.position = Vector2(340,560)
	motion_save_label.size = Vector2(600,28)
	motion_save_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	motion_save_label.add_theme_font_size_override("font_size",18)
	motion_save_label.add_theme_color_override("font_outline_color",Color.BLACK)
	motion_save_label.add_theme_constant_override("outline_size",4)
	motion_save_label.hide()
	layer.add_child(motion_save_label)
	keyboard_purpose.position = Vector2(170,366)
	keyboard_purpose.size = Vector2(940,34)
	keyboard_purpose.add_theme_font_size_override("font_size",22)
	keyboard_purpose.add_theme_color_override("font_outline_color",Color.BLACK)
	keyboard_purpose.add_theme_constant_override("outline_size",5)
	keyboard_purpose.z_index = 100
	keyboard_purpose.mouse_filter = Control.MOUSE_FILTER_IGNORE
	keyboard_purpose.hide()
	layer.add_child(keyboard_purpose)
	call_deferred("_finish_setup")

func _finish_setup() -> void:
	if not game.is_node_ready(): await game.ready
	game.left_controller.configure_switch_haptics(motion, "left")
	game.right_controller.configure_switch_haptics(motion, "right")
	game.xr_origin.transform = Transform3D(Basis.IDENTITY,Vector3(0,Settings.player_height_offset,0))
	var camera := game.get_node("XROrigin3D/XRCamera3D") as Camera3D
	camera.position = Vector3(0,1.45,CAMERA_DEFAULT_DEPTH)
	camera.look_at(Vector3(0,1.4,-5))
	camera.current = true
	camera.cull_mask = 1
	# The head collision stays at the gameplay beat line, not the TV viewing camera.
	(game.get_node("XROrigin3D/XRCamera3D/PlayerHead") as Node3D).position.z = -CAMERA_DEFAULT_DEPTH
	game.left_controller.position = Vector3(-0.3,1.05,0.05)
	game.right_controller.position = Vector3(0.3,1.05,0.05)
	game.left_ui_raycast.set_process(false)
	game.right_ui_raycast.set_process(false)
	for ray in [game.left_ui_raycast,game.right_ui_raycast]:
		ray.active = false
		ray.set_physics_process(false)
	_flat_panel(game.main_menu,Rect2(292,86,946,540))
	_flat_panel(game.pause_menu,Rect2(340,160,600,400))
	_configure_pause_buttons()
	# Preserve the original controls, but give six-axis trim rows enough TV
	# width. Otherwise their minimum size pushes toggles beyond the viewport.
	game.settings_panel.size.x = 1120
	var settings_scroll := game.settings_panel.get_node("ScrollContainer") as ScrollContainer
	settings_scroll.offset_right = 1093
	settings_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	settings_scroll.follow_focus = true
	# A flat OptionButton does not draw the focused fill, leaving dark focus
	# text on the dark panel. Use the shared button style for readability.
	game.settings_panel.saber_control.flat = false
	var settings_legend := game.settings_panel.get_node("note") as Label
	settings_legend.offset_top = 30
	settings_legend.offset_bottom = 44
	settings_legend.offset_right = 1093
	game.settings_panel.get_node("ScrollContainer/VBox/audio/music/music_label").text = "Music"
	for item in [["defaults",772.0],["apply",944.0]]:
		var button := game.settings_panel.get_node(item[0]) as Button
		button.position.x = item[1]
	game.settings_panel.get_node("defaults").text = "Y  Default"
	game.settings_panel.get_node("apply").text = "X  Apply"
	_flat_panel(game.settings_canvas,Rect2(80,88,1120,565))
	for setting in [game.settings_panel.spectator_view_control,game.settings_panel.spectator_hud_control]:
		setting.disabled = true
		setting.text = "Second-window " + ("view" if setting == game.settings_panel.spectator_view_control else "HUD") + ": unavailable on Switch"
		setting.tooltip_text = "The main TV game view and score HUD remain active. Switch does not provide the original separate desktop spectator window."

	# Keep the original keyboard for song searches; records skip name entry.
	_flat_panel(game.name_selector_canvas,Rect2(400,344,480,52))
	_flat_panel(game.highscore_keyboard.get_node("OQ_UI2DCanvas_TextInput"),Rect2(320,400,640,45))
	_flat_panel(game.highscore_keyboard.get_node("OQ_UI2DCanvas_Keyboard"),Rect2(170,450,940,180))
	var song_bounds := game.main_menu.ui_control.get_global_rect()
	_flat_panel(game.highscore_canvas,Rect2(18,song_bounds.position.y,260,song_bounds.size.y))
	_configure_home_panel_style()
	game.highscore_keyboard._keyboard.switch_text_target = game.highscore_keyboard._text_edit
	source_canvas = game.get_node("MapSourceDialogs/MapDownload_Canvas")
	catalog_canvas = game.get_node("MapSourceDialogs/BeatSaver_Canvas")
	catalog_panel = catalog_canvas.ui_control
	catalog_panel.get_node("search").text = "X  Search"
	catalog_panel.get_node("download").text = "Y  Download"
	online_keyboard = game.online_search_keyboard
	_flat_panel(source_canvas,Rect2(160,88,960,550))
	_flat_panel(catalog_canvas,Rect2(100,88,1080,550))
	_flat_panel(online_keyboard.get_node("OQ_UI2DCanvas_TextInput"),Rect2(320,400,640,45))
	_flat_panel(online_keyboard.get_node("OQ_UI2DCanvas_Keyboard"),Rect2(170,450,940,180))
	online_keyboard._keyboard.switch_text_target = online_keyboard._text_edit
	game.highscore_keyboard._text_edit.placeholder_text = "Search local songs"
	online_keyboard._text_edit.placeholder_text = "Search BeatSaver songs"
	catalog_button = Button.new()
	catalog_button.text = "Online songs"
	catalog_button.position = Vector2(1000,25)
	catalog_button.size = Vector2(230,44)
	catalog_button.pressed.connect(open_catalog_sources)
	layer.add_child(catalog_button)
	upload_button = Button.new()
	upload_button.text = "Local upload"
	upload_button.position = Vector2(750,25)
	upload_button.size = Vector2(230,44)
	upload_button.pressed.connect(open_local_upload)
	layer.add_child(upload_button)
	lan_panel = preload("res://switch_adapter/lan_import_panel.gd").new()
	layer.add_child(lan_panel)
	lan_panel.closed.connect(_local_upload_closed)
	lan_panel.installed.connect(func(_result: Dictionary) -> void: game.menu._load_playlists())

	# The original score nodes keep their data updates; presentation uses a TV HUD.
	game.endscore.position = Vector3(0,1.7,-0.8)
	game.endscore.scale = Vector3.ONE * 2.3
	var result_mesh := game.get_node("EndScore") as MeshInstance3D
	var result_material := result_mesh.get_active_material(0).duplicate() as ShaderMaterial
	result_material.shader = preload("res://switch_adapter/tv_panel.gdshader")
	result_material.set_shader_parameter("background_color",tv_style.BACKGROUND)
	result_material.set_shader_parameter("border_color",tv_style.BORDER)
	result_mesh.material_override = result_material
	# Keep the original result panel, score data and reveal animations while
	# scaling the text to match the rest of the TV interface.
	game.endscore.get_node("NameLabel").position.x = -0.875
	game.endscore.get_node("Details").scale = Vector3.ONE * 0.68
	game.endscore.get_node("PercentIndicator/PercentLabel").scale = Vector3.ONE * 0.68
	game.endscore.get_node("GradeViewport/GradeLabel").add_theme_font_size_override("normal_font_size", 100)
	for path in ["FCViewport/FCLabel", "NRViewport/NRLabel"]:
		game.endscore.get_node(path).add_theme_font_size_override("normal_font_size", 26)
	if OS.has_feature("switch") or "--saber-cam" in OS.get_cmdline_user_args(): _install_saber_cam()
	home_browser.configure(self)
	menu_controls = home_browser.controls()
	result_actions.name = "ResultActions"
	result_actions.position = Vector2(360,548)
	result_actions.size = Vector2(560,56)
	result_actions.add_theme_constant_override("separation",20)
	for button in [result_repeat,result_menu]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size",18)
		result_actions.add_child(button)
	result_repeat.text = "Repeat"
	result_menu.text = "Main Menu"
	result_repeat.pressed.connect(func(): if can_start(): game._restart_button())
	result_menu.pressed.connect(game._main_menu_button)
	result_repeat.focus_neighbor_left = result_repeat.get_path_to(result_menu)
	result_repeat.focus_neighbor_right = result_repeat.get_path_to(result_menu)
	result_menu.focus_neighbor_left = result_menu.get_path_to(result_repeat)
	result_menu.focus_neighbor_right = result_menu.get_path_to(result_repeat)
	result_actions.hide()
	layer.add_child(result_actions)
	tv_style.install(layer)
	song_title_fonts.apply_to_game(game, catalog_panel)
	initialized = true
	_state_changed()

func _install_saber_cam() -> void:
	if saber_cam_receiver != null: return
	saber_cam_receiver = SaberCamReceiver.new()

func toggle_saber_cam() -> void:
	if saber_cam_receiver == null: return
	var state: String = str(saber_cam_receiver.status().state)
	if state in ["starting", "waiting", "pairing", "connected"]: saber_cam_receiver.stop()
	else: saber_cam_receiver.start()

# LAN discovery, clock sync and parsing happen on the receiver's worker. The game
# consumes at most one already-validated snapshot per physics frame.
func _update_saber_cam_input(now: int) -> bool:
	if saber_cam_receiver == null: return false
	var state: Dictionary = saber_cam_receiver.status()
	var active: bool = state.state in ["starting", "waiting", "pairing", "connected"]
	if not active:
		if phone_was_active:
			phone_input = CameraInput.new()
			phone_position = {"left":null,"right":null}
			phone_depth = {"left":null,"right":null}
			phone_position_live = {"left":false,"right":false}
			phone_position_ids = {"left":"","right":""}
			phone_reset = {"left":true,"right":true}
		phone_was_active = false
		return false
	phone_was_active = true
	var snapshot: Dictionary = saber_cam_receiver.take_latest()
	if not snapshot.is_empty():
		# The receiver validated this snapshot on its worker. Preserve its real
		# receive time so time spent waiting for the next physics tick still ages it.
		phone_input.apply_validated_snapshot(snapshot)
	return true

func _flat_panel(canvas: OQ_UI2DCanvas, bounds: Rect2) -> void:
	var control := canvas.ui_control
	var original_size := bounds.size if canvas == game.highscore_canvas else control.size
	control.set_meta("switch_canvas", canvas)
	control.reparent(layer)
	for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]: control.set_anchor(side,0.0)
	control.size = original_size
	var factor := minf(bounds.size.x / original_size.x,bounds.size.y / original_size.y)
	control.scale = Vector2.ONE * factor
	control.position = bounds.position + (bounds.size - original_size * factor) * 0.5
	canvas.mesh_instance.hide()
	canvas.disable_collision = true
	canvas.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	for child in control.find_children("*","Control",true,false):
		var readable := ceili(16.0 / factor)
		if child.get_theme_font_size("font_size") < readable: child.add_theme_font_size_override("font_size", readable)
		if child is RichTextLabel:
			for name in ["normal_font_size","bold_font_size","italics_font_size","bold_italics_font_size","mono_font_size"]:
				if child.get_theme_font_size(name) < readable: child.add_theme_font_size_override(name, readable)
		if child is BaseButton or child is ItemList or child is Range: child.focus_mode = Control.FOCUS_ALL
	panels.append([canvas,control])

func _configure_pause_buttons() -> void:
	var panel := game.pause_menu.ui_control
	var names := ["continue","restart","mainmenu"]
	for i in names.size():
		var button := panel.get_node(names[i]) as Button
		button.focus_neighbor_top = button.get_path_to(panel.get_node(names[posmod(i-1,names.size())]))
		button.focus_neighbor_bottom = button.get_path_to(panel.get_node(names[(i+1)%names.size()]))

func _configure_home_panel_style() -> void:
	# The original VR panels have different TV scales. Keep their visible
	# outline widths equal, and align the score panel to the actual song panel.
	for panel: Control in [game.main_menu.ui_control,game.highscore_canvas.ui_control]:
		var style := StyleBoxFlat.new()
		style.bg_color = tv_style.BACKGROUND
		style.border_color = tv_style.BORDER
		style.set_border_width_all(roundi(2.0 / panel.scale.x))
		panel.add_theme_stylebox_override("panel",style)

func _physics_process(dt: float) -> void:
	if not initialized: return
	if previous_state != game.gamestate: _state_changed()
	if game.gamestate == game.gamestate_playing:
		game.xr_origin.position.z += Input.get_axis("switch_move_forward","switch_move_backward") * FORWARD_MOVE_SPEED * dt
	if camera_input != null:
		_update_automatic_control_mode(true)
		_camera_physics(dt)
		return
	var phone_now := Time.get_ticks_msec()
	var phone_active := _update_saber_cam_input(phone_now)
	# The worker can publish after this frame starts; compare its receive time
	# with a fresh tick so a just-arrived sample is usable immediately.
	phone_now = Time.get_ticks_msec()
	var phone_connected := phone_active and _phone_connected()
	_update_automatic_control_mode(phone_connected)
	if phone_connected:
		_sync_camera_space(phone_input)
		var head: Variant = _camera_head_position(phone_input,phone_now)
		if head != null: _update_camera_body(head,dt)
	else:
		_update_body(dt)
	for side: String in ["left","right"]:
		var status: Dictionary = motion.side_status(side)
		var controller: BeepSaberController = game.left_controller if side == "left" else game.right_controller
		var saber: LightSaber = game.left_saber if side == "left" else game.right_saber
		var reset: bool = revisions[side] != status.revision or not status.ready or dt > 0.1
		var relative: Basis = motion.get_pose(side) if status.ready else Basis.IDENTITY
		var orientation: Basis = _recentered_orientation(relative,saber) if status.ready else Basis.IDENTITY
		# Position depends on the final game-space pose, never on how far this
		# hand has moved from a mode-specific recenter reference.
		var arm_pose: Dictionary = virtual_arm.sample(side, orientation,
			int(status.revision), bool(status.ready), dt, "fixed" if phone_connected else virtual_arm_mode, virtual_elbow_compensation)
		reset = reset or arm_pose.reset_history
		controller.set_meta("switch_virtual_arm", true)
		var shoulder_offset: Dictionary = shoulder_compensation.sample(side, orientation, int(status.revision), bool(status.ready), dt, control_mode == "dynamic")
		reset = reset or shoulder_offset.reset_history
		var input_motion: bool = arm_pose.get("input_motion", false)
		if phone_connected: input_motion = true # Camera translation is input, not synthetic elbow easing.
		if control_mode == "dynamic":
			# Derive the true blade lever from the current scene, including the
			# upstream saber offset and user trim. Assist translation never opens
			# a cut gate on its own; the visible and collision trajectory still agree.
			var local_tip: Vector3 = controller.to_local(saber.saber_visual.tip.global_position)
			var rotation_gate: Dictionary = RotationCutGuard.sample(orientation, rotation_history.get(side, orientation), local_tip, dt, reset or not rotation_history.has(side))
			input_motion = input_motion and rotation_gate.allowed
		rotation_history[side] = orientation
		controller.set_meta("switch_input_motion", input_motion)
		if arm_pose.valid:
			controller.transform = Transform3D(orientation, arm_pose.transform.origin)
			controller.position += Vector3(body_x, body_y, 0.0) + shoulder_offset.offset
		if phone_connected:
			var point: Variant = _camera_hand_position(phone_input,side,phone_now)
			var sample: Variant = phone_input.sample(side,phone_now)
			var fresh: bool = point != null
			if fresh:
				var identity: String = phone_input.session + "/" + str(phone_input.mapping_revision) + "/" + str(sample.continuity)
				if not phone_position_live[side] or phone_position_ids[side] != identity: reset = true
				phone_position[side] = point
				if phone_depth[side] == null: phone_depth[side] = 0.05
				phone_position_ids[side] = identity
			phone_position_live[side] = fresh
			if arm_pose.valid and phone_position[side] != null:
				controller.position.x = clampf(phone_position[side].x-position_origin.x,-1.1,1.1)
				controller.position.y = clampf(phone_position[side].y-position_origin.y,0.3,2.0)
				if phone_depth[side] != null: controller.position.z = float(phone_depth[side])
		if phone_reset[side]: reset = true; phone_reset[side] = false
		if reset:
			ready_frames[side] = 0
			var tip := saber.saber_visual.tip.global_position
			saber.saber_end = tip
			saber.saber_end_past = tip
			if saber._swing_cast._prev_ray_positions.size() > 0:
				for index in saber._swing_cast._prev_ray_positions.size():
					saber._swing_cast._prev_ray_positions[index] = saber._swing_cast._rays[index].global_position
		else: ready_frames[side] += 1
		revisions[side] = status.revision
		var valid: bool = status.ready and arm_pose.valid and shoulder_offset.valid and ready_frames[side] >= 2 and dt <= 0.1
		controller.set_meta("switch_pose_valid",valid)
		saber.set_swingcast_enabled(valid and game.gamestate == game.gamestate_playing)

# Monocular image coordinates are a bounded game-plane approximation, not 3D tracking.
func _camera_physics(dt: float) -> void:
	var now := Time.get_ticks_msec()
	camera_input.poll(now)
	if not camera_visual_mode: camera_motion.poll(now)
	var version: Variant = camera_input.frame.get("version",0)
	var mode_matches: bool = version == 2 if camera_visual_mode else (version == 3 or version == 4)
	_sync_camera_space(camera_input)
	var head: Variant = _camera_head_position(camera_input,now) if mode_matches else null
	if head != null: _update_camera_body(head,dt)
	for side: String in ["left", "right"]:
		var point: Variant = camera_input.point(side, now) if mode_matches else null
		var controller: BeepSaberController = game.left_controller if side == "left" else game.right_controller
		var saber: LightSaber = game.left_saber if side == "left" else game.right_saber
		var sample: Variant = camera_input.sample(side, now)
		var position_id: String = camera_input.session + "/" + str(camera_input.mapping_revision) + "/" + str(sample.continuity) if sample != null else ""
		var identity := position_id
		var orientation: Variant = null
		var position := controller.position
		var valid := false
		var position_reset := false
		if camera_visual_mode:
			valid = mode_matches and camera_input.can_hit(side,now) and dt <= 0.1
			saber.visible = mode_matches and point != null
			if point != null:
				var direction := Vector3(-float(sample.direction[0]),float(sample.direction[1]),0).normalized()
				orientation = Basis(Quaternion(saber.transform.basis.y.normalized(),direction))
				position = Vector3(clampf((point.x-0.5)*2.2-position_origin.x,-1.1,1.1),clampf(point.y*2.0-position_origin.y,0.3,2.0),0.05)
		else:
			var recenter: bool = camera_motion.consume_recenter(side)
			if recenter and game.gamestate in [game.gamestate_playing,game.gamestate_paused]: _request_recenter(side)
			orientation = camera_motion.orientation(side,recenter_direction,saber.transform.basis.y,now)
			identity = camera_motion.session + "/imu/" + str(camera_motion.revisions[side])
			# IMU is authoritative. A missing camera sample never revokes orientation or hits.
			valid = orientation != null and dt <= 0.1
			saber.visible = orientation != null
			var mapped: Variant = _camera_hand_position(camera_input,side,now) if mode_matches else null
			var fresh_position: bool = mapped != null
			if fresh_position:
				position_reset = not camera_position_live[side] or position_id != camera_position_continuity[side]
				phone_position[side] = mapped
				camera_position_continuity[side] = position_id
			camera_position_live[side] = fresh_position
			# Reuse the held game-space point on desktop too, so X translates a
			# temporarily missing hand exactly as it does on the Switch path.
			if phone_position[side] != null:
				position = Vector3(clampf(phone_position[side].x-position_origin.x,-1.1,1.1),clampf(phone_position[side].y-position_origin.y,0.3,2.0),VirtualArmModel.REST_HAND_DEPTH)
		var continuous: bool = valid and camera_valid[side] and identity == camera_continuity[side] and not position_reset
		# Monocular points are a game-plane proxy, not measured 3D arm travel.
		controller.set_meta("switch_virtual_arm",true)
		controller.set_meta("switch_input_motion",continuous)
		controller.set_meta("switch_pose_valid",continuous)
		controller.transform = Transform3D(orientation if orientation != null else controller.transform.basis,position)
		if not continuous:
			var tip := saber.saber_visual.tip.global_position
			saber.saber_end = tip
			saber.saber_end_past = tip
			for index in saber._swing_cast._prev_ray_positions.size():
				saber._swing_cast._prev_ray_positions[index] = saber._swing_cast._rays[index].global_position
		saber.set_swingcast_enabled(continuous and game.gamestate == game.gamestate_playing)
		camera_valid[side] = valid
		camera_continuity[side] = identity

func _head_game_position(point: Vector2) -> Vector2:
	return Vector2((point.x-0.5)*2.2,(point.y-0.55)*1.3)

func _sync_camera_space(source) -> void:
	var identity: String = source.space_identity()
	if identity.is_empty() or identity == camera_space_identity: return
	camera_space_identity = identity
	# Held phone positions belong to the old reference. Keep the displayed grips
	# while the new coordinate space is waiting for a face or a fresh wrist.
	for side: String in ["left","right"]:
		if phone_position[side] != null:
			var controller: BeepSaberController = game.left_controller if side == "left" else game.right_controller
			phone_position[side] = Vector2(controller.position.x,controller.position.y)
	position_origin = Vector2.ZERO
	_reset_position_sweeps()

func _camera_head_position(source, now: int) -> Variant:
	var point: Variant = source.point("head",now)
	if point == null: return null
	return point if source.uses_game_space() else _head_game_position(point)

func _camera_hand_position(source, side: String, now: int) -> Variant:
	var point: Variant = source.point(side,now)
	if point == null: return null
	return point if source.uses_game_space() else Vector2((point.x-0.5)*2.2,point.y*2.0)

func _reset_position_sweeps() -> void:
	phone_reset = {"left":true,"right":true}
	camera_valid = {"left":false,"right":false}
	for saber in [game.left_saber,game.right_saber]:
		saber.set_swingcast_enabled(false)
		saber.controller.set_meta("switch_pose_valid",false)
		saber.controller.set_meta("switch_input_motion",false)

func _update_camera_body(raw: Vector2, dt: float) -> void:
	if not raw.is_finite() or not is_finite(dt) or dt <= 0.0: return
	if position_center_pending:
		position_origin = raw
		position_center_pending = false
		body_x = 0.0; body_y = 0.0
		_reset_position_sweeps()
	# The sender already normalized and smoothed this head point. Only the
	# player's local recenter translation and playable-area bounds remain here.
	var centered := raw-position_origin
	body_x = clampf(centered.x,-1.1,1.1)
	body_y = clampf(centered.y,-0.65,0.35)
	(game.get_node("XROrigin3D/XRCamera3D") as Camera3D).position = Vector3(body_x,1.45+body_y,CAMERA_DEFAULT_DEPTH)

func _center_game_position() -> void:
	var source = camera_input
	if source == null and _phone_connected(): source = phone_input
	if source != null: _sync_camera_space(source)
	var head: Variant = _camera_head_position(source,Time.get_ticks_msec()) if source != null else null
	if head != null:
		position_origin = head
		position_center_pending = false
	elif source != null:
		# Center what is currently visible immediately, then use the next valid
		# head sample as the reference without a stationary or confidence wait.
		position_origin += Vector2(body_x,body_y)
		position_center_pending = true
	else:
		position_origin = Vector2.ZERO
		position_center_pending = false
	body_x = 0.0; body_y = 0.0
	game.xr_origin.position.z = 0.0
	(game.get_node("XROrigin3D/XRCamera3D") as Camera3D).position = Vector3(0,1.45,CAMERA_DEFAULT_DEPTH)
	_reset_position_sweeps()
	_show_control_status("Position centered")

# A bounded non-VR replacement for room-scale wall avoidance. These are virtual
# body offsets, never advertised as measured Joy-Con position tracking.
func _update_body(dt: float) -> void:
	var x := 0.0
	var crouch := 0.0
	if game.gamestate == game.gamestate_playing:
		x = Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
		crouch = maxf(0.0, Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
		if Input.is_physical_key_pressed(KEY_J): x = -1.0
		elif Input.is_physical_key_pressed(KEY_L): x = 1.0
		if Input.is_physical_key_pressed(KEY_K): crouch = 1.0
		if absf(x) < 0.18: x = 0.0
		if crouch < 0.18: crouch = 0.0
	body_x = move_toward(body_x, x * 1.1, dt * 3.0)
	body_y = move_toward(body_y, -crouch * 0.65, dt * 3.0)
	var camera := game.get_node("XROrigin3D/XRCamera3D") as Camera3D
	camera.position = Vector3(body_x,1.45+body_y,CAMERA_DEFAULT_DEPTH)
	# The virtual arm applies body offsets after its local shoulder pose; the XR
	# origin still owns the existing player-height offset.

func _process(dt: float) -> void:
	if not initialized: return
	if camera_input != null and OS.get_environment("OPENSABER_CAMERA_DIAGNOSTICS") == "1":
		camera_metrics_elapsed += dt
		camera_metrics_frames += 1
		camera_metrics_max_delta = maxf(camera_metrics_max_delta, dt)
		if camera_metrics_elapsed >= 5.0:
			print("CAMERA_GAME_PERF ", JSON.stringify({"fps": camera_metrics_frames / camera_metrics_elapsed, "max_frame_ms": camera_metrics_max_delta * 1000.0}))
			camera_metrics_elapsed = 0.0
			camera_metrics_frames = 0
			camera_metrics_max_delta = 0.0
	_update_spin_repeat(dt)
	layer.visible = game._startup_intro.finished
	var now_usec := Time.get_ticks_usec()
	var wall_dt := float(now_usec - last_frame_usec) / 1000000.0 if last_frame_usec > 0 else dt
	last_frame_usec = now_usec
	_update_tv_presentation()
	_update_hint_visibility()
	control_status.visible = Time.get_ticks_msec() < control_status_until_msec and game.gamestate in [game.gamestate_playing, game.gamestate_paused]
	for panel in panels:
		panel[1].visible = panel[0].is_visible_in_tree()
		if lan_panel.visible: panel[1].visible = false
		if game.map_source_dialogs.visible and panel[0] in [game.main_menu,game.highscore_canvas]: panel[1].visible = false
		panel[0].viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	catalog_button.visible = false
	upload_button.visible = false
	upload_button.disabled = catalog_panel._download_active or not catalog_panel.downloading.is_empty() or catalog_panel._install_thread != null
	catalog_button.disabled = _local_upload_busy()
	keyboard_purpose.visible = (game.highscore_keyboard.visible or online_keyboard.visible) and not lan_panel.visible
	if keyboard_purpose.visible:
		keyboard_purpose.position = Vector2(170,366)
		keyboard_purpose.size.x = 940.0
		keyboard_purpose.text = "Search BeatSaver songs. Enter searches; B cancels." if online_keyboard.visible else "Search local songs. Enter confirms; B cancels."
	frame_count += 1
	frame_sum += wall_dt
	frame_max = maxf(frame_max,wall_dt)
	var performance_phase := "playing" if game.gamestate==game.gamestate_playing else ("paused" if game.gamestate==game.gamestate_paused else "menu")
	if runtime_performance.observe_frame(wall_dt,performance_phase):
		var native_phases := {}
		if Engine.has_singleton("NXMotion"):
			var performance_backend := Engine.get_singleton("NXMotion")
			if performance_backend.has_method("get_performance_status"): native_phases=performance_backend.get_performance_status()
		var performance_row: Dictionary = runtime_performance.take(native_phases,motion.take_performance_status())
		performance_row["mode"]=control_mode
		performance_row["recenter_direction"]=recenter_direction
		if recenter_direction == "auto":
			performance_row["auto_tilt"]={"left":motion.auto_tilt_details("left"),"right":motion.auto_tilt_details("right")}
		performance_row["playing"]=game.gamestate==game.gamestate_playing
		timing_diagnostics.append(performance_row)
	timing_diagnostics.poll(game, control_mode, frame_max)
	diagnostic_time += wall_dt
	audio_log_elapsed += wall_dt
	if diagnostic_time >= 1.0:
		frame_text = "Frame mean %.1f ms / max %.1f ms" % [frame_sum*1000.0/maxi(frame_count,1),frame_max*1000.0]
		if Engine.has_singleton("NXMotion"):
			var backend := Engine.get_singleton("NXMotion")
			if backend.has_method("get_audio_status"):
				var audio_status: Dictionary = backend.get_audio_status()
				frame_text += " | Audio " + str(audio_status)
				if audio_log_elapsed >= 5.0:
					audio_log_elapsed = 0.0
					print("AUDIO_STATUS ", JSON.stringify({"t_ms":Time.get_ticks_msec(),"native":audio_status,"song_playing":game.song_player.playing,"song_paused":game.song_player.stream_paused,"song_position":game.song_player.get_playback_position(),"preview_playing":game.menu.song_preview.playing,"frame_mean_ms":frame_sum*1000.0/maxi(frame_count,1),"frame_max_ms":frame_max*1000.0}))
		frame_count = 0
		frame_sum = 0.0
		frame_max = 0.0
		diagnostic_time = 0.0
	feedback.visible = Time.get_ticks_msec() < feedback_until_msec
	flash.color.a = maxf(0.0,flash.color.a-dt*0.5)
	var left: Dictionary = camera_motion.side_status("left",Time.get_ticks_msec()) if camera_input != null and not camera_visual_mode else motion.side_status("left")
	var right: Dictionary = camera_motion.side_status("right",Time.get_ticks_msec()) if camera_input != null and not camera_visual_mode else motion.side_status("right")
	if game.gamestate == game.gamestate_playing and (not left.get("ready",false) or not right.get("ready",false)):
		var missing: Array[String] = []
		if not left.get("ready",false): missing.append("L")
		if not right.get("ready",false): missing.append("R")
		control_status.text = "Waiting for controller tracking: " + "/".join(missing)
		control_status.show()
	elif control_status.text.begins_with("Waiting for controller tracking:"):
		control_status_until_msec = 0
		control_status.hide()
	hint.text = "D-pad up/down: forward/back | L/ZL: left center | R/ZR: right center | Y: center angle (%s) | X: center position" % _recenter_direction_name()

func _update_hint_visibility() -> void:
	# Only a paused, loaded song shows the bottom control guide. Other labels,
	# score/combo, error messages and the mode selector keep their own rules.
	hint.visible = game.gamestate == game.gamestate_paused and Map.current_info != null and game.song_player.stream != null and game.song_player.stream_paused

func _update_tv_presentation() -> void:
	# Keep statistics out of the note lane and independent of camera/body motion.
	game.multiplier_label.hide()
	game.point_label.hide()
	game.percent_indicator.hide()
	gameplay_hud.visible = game.gamestate in [game.gamestate_playing,game.gamestate_paused]
	result_actions.visible = game.gamestate == game.gamestate_mapcomplete
	if result_actions.visible:
		for name in ["Repeat","MainMenu"]:
			game.endscore.get_node(name).hide()
		game.endscore.set_buttons_disabled(true)
	hud_score.text = (game.point_label.mesh as TextMesh).text
	hud_combo.text = (game.multiplier_label.mesh as TextMesh).text
	hud_accuracy.text = "Hit rate\n" + game.percent_indicator.label.text
	var menu_overlay := game.gamestate in [game.gamestate_paused,game.gamestate_mapcomplete,game.gamestate_newhighscore]
	for saber in [game.left_saber,game.right_saber]:
		saber.visible = not menu_overlay
	for ray in [game.left_ui_raycast,game.right_ui_raycast]:
		ray.hide()
	motion_save_label.hide()
	if game.gamestate == game.gamestate_paused and motion.has_method("diagnostic_save_status"):
		var saved: Dictionary = motion.diagnostic_save_status()
		if not saved.is_empty():
			motion_save_label.text = "Motion log saved" if saved.get("ok",false) and saved.get("verified",false) else "Motion log could not be saved"
			motion_save_label.modulate = Color("b9f3ce") if saved.get("ok",false) else Color("ffd45c")
			motion_save_label.show()

func _state_changed() -> void:
	if game.gamestate == game.gamestate_playing:
		_start_retry_reason = ""
		_start_retry_until_msec = 0
		_start_override_until_msec = 0
	if timing_diagnostics.active:
		timing_diagnostics.append({"kind":"state", "t_ms":Time.get_ticks_msec(), "state":game.gamestate.get_script().resource_path.get_file().get_basename(), "clock":timing_diagnostics.clock(game)})
		if game.gamestate not in [game.gamestate_playing, game.gamestate_paused]: timing_diagnostics.finish()
		elif game.gamestate == game.gamestate_paused: timing_diagnostics.flush()
	_sync_motion_diagnostics()
	_update_tv_presentation()
	for saber in [game.left_saber,game.right_saber]:
		saber.saber_visual.tail.last_pos.clear()
		saber.saber_visual.tail.imm_geo.clear_surfaces()
	position_center_down = Input.is_action_pressed("switch_center_position")
	recenter_mode_down = Input.is_action_pressed("switch_recenter_direction")
	for side in ["left","right"]: recenter_pressed[side] = Input.is_action_pressed("switch_"+side+"_recenter")
	_update_hint_visibility()
	if lan_panel != null and lan_panel.visible and game.gamestate != game.gamestate_mapselection: lan_panel.cancel_and_close()
	motion.stop_rumble()
	motion.set_haptics_paused(game.gamestate == game.gamestate_paused)
	if game.gamestate == game.gamestate_playing: _request_recenter()
	virtual_arm.reset()
	shoulder_compensation.reset()
	rotation_history.clear()
	previous_state = game.gamestate
	ready_frames = {"left":0,"right":0}
	camera_valid = {"left":false,"right":false}
	game.endscore.position.y = 1.65
	game.endscore.scale = Vector3.ONE * 2.3
	if game.gamestate == game.gamestate_mapselection:
		game.menu.songs_menu.grab_focus()
	elif game.gamestate == game.gamestate_paused:
		# Synchronize flattened visibility before assigning controller focus.
		game.pause_menu.ui_control.visible = game.pause_menu.is_visible_in_tree()
		game.pause_menu.ui_control.get_node("continue").grab_focus()
	elif game.gamestate == game.gamestate_settings:
		game.settings_panel.audio_master_control.grab_focus()
		home_browser._ensure_setting_visible.call_deferred(game.settings_panel.audio_master_control)
	elif game.gamestate == game.gamestate_mapcomplete: result_repeat.grab_focus()

func focus_keyboard(prefer_enter: bool = false) -> void:
	if not game.highscore_keyboard.visible: return
	if game.gamestate == game.gamestate_mapselection:
		game.highscore_keyboard._text_edit.placeholder_text = "Search local songs"
	for panel in panels:
		if game.highscore_keyboard.is_ancestor_of(panel[0]): panel[1].visible = true
	var keyboard := game.highscore_keyboard._keyboard
	if prefer_enter and not keyboard._enter_button.disabled: keyboard._enter_button.grab_focus()
	elif not keyboard._all_letter_buttons.is_empty(): keyboard._all_letter_buttons[0].grab_focus()

func _focus_first(control: Control) -> void:
	for child in control.find_children("*","Control",true,false):
		if child is BaseButton and child.is_visible_in_tree() and not child.disabled:
			child.grab_focus()
			return

func _update_spin_repeat(dt: float) -> void:
	if _spin_direction == 0: return
	if not is_instance_valid(_spin_target) or game.gamestate != game.gamestate_settings or get_viewport().gui_get_focus_owner() != _spin_target:
		_spin_direction = 0
		_spin_target = null
		return
	_spin_repeat_wait -= minf(maxf(dt, 0.0), 0.1)
	if _spin_repeat_wait <= 0.0:
		_spin_target.value += _spin_direction * _spin_target.step
		_spin_repeat_wait = 0.12

func _handle_settings_spin(event: InputEvent) -> bool:
	if not event is InputEventJoypadMotion or event.axis != JOY_AXIS_LEFT_X: return false
	if absf(event.axis_value) <= 0.25:
		_spin_direction = 0
		_spin_target = null
		return false
	if game.gamestate != game.gamestate_settings: return false
	var focused := get_viewport().gui_get_focus_owner()
	if not focused is SpinBox or not game.settings_panel.is_ancestor_of(focused): return false
	if absf(event.axis_value) >= 0.65:
		var direction := 1 if event.axis_value > 0.0 else -1
		if _spin_target != focused or _spin_direction != direction:
			_spin_target = focused
			_spin_direction = direction
			_spin_repeat_wait = 0.45
			_spin_target.value += direction * _spin_target.step
	return true

func _input(event: InputEvent) -> void:
	if not initialized: return
	if not game._startup_intro.finished:
		get_viewport().set_input_as_handled()
		return
	if game._map_start_in_progress:
		if event.is_action_pressed("ui_cancel"): game._render_preparation.cancel()
		get_viewport().set_input_as_handled()
		return
	if _handle_settings_spin(event):
		get_viewport().set_input_as_handled()
		return
	if home_browser.handle_input(event):
		get_viewport().set_input_as_handled()
		return
	if event.is_action("switch_recenter_direction"):
		var allowed := game.gamestate == game.gamestate_paused
		if event.is_released():
			recenter_mode_down = Input.is_action_pressed("switch_recenter_direction")
		elif event.is_pressed() and not event.is_echo():
			if not recenter_mode_down and allowed: _cycle_recenter_direction()
			recenter_mode_down = true
		if allowed: get_viewport().set_input_as_handled()
		return
	if event.is_action("switch_center_position"):
		var allowed := _can_center_position()
		if event.is_released():
			position_center_down = Input.is_action_pressed("switch_center_position")
		elif event.is_pressed() and not event.is_echo():
			if not position_center_down and allowed: _center_game_position()
			position_center_down = true
		if allowed: get_viewport().set_input_as_handled()
		return
	if event.is_echo(): return
	if game.gamestate == game.gamestate_paused and (event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right")):
		var pause_controls: Array[Control] = []
		for name in ["continue","restart","mainmenu"]:
			var child := game.pause_menu.ui_control.get_node(name) as Button
			if child.is_visible_in_tree() and not child.disabled: pause_controls.append(child)
		if not pause_controls.is_empty():
			var index := pause_controls.find(get_viewport().gui_get_focus_owner())
			pause_controls[posmod(index + (1 if event.is_action_pressed("ui_right") else -1),pause_controls.size())].grab_focus()
		get_viewport().set_input_as_handled()
		return
	for side: String in ["left","right"]:
		var action := "switch_"+side+"_recenter"
		if event.is_action(action):
			var pressed := Input.is_action_pressed(action)
			if pressed and not recenter_pressed[side]:
				var result: Dictionary = _request_recenter(side, true)
				if side in result.get("completed",[]): cut_feedback(side.to_upper()+" RECENTERED",0,true)
				else: cut_feedback(side.to_upper()+": "+str(result.get("blocked",{}).get(side,"NOT READY")),0,false)
			recenter_pressed[side] = pressed
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("switch_diagnostics"):
		diagnostic = not diagnostic
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") or event.is_action_pressed("switch_pause"):
		_cancel()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		if game.gamestate == game.gamestate_mapselection and not game.map_source_dialogs.visible and not lan_panel.visible:
			var focused := get_viewport().gui_get_focus_owner()
			if focused == game.menu.songs_menu:
				game.menu.diff_menu.grab_focus()
				get_viewport().set_input_as_handled()
			elif focused == game.menu.diff_menu:
				game.menu._on_Play_Button_pressed()
				get_viewport().set_input_as_handled()
	elif game.gamestate == game.gamestate_mapselection and not game.highscore_keyboard.visible and (event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right")):
		if online_keyboard.visible or lan_panel.visible or game.menu.playlist_selector.get_popup().visible: return # Nested controls own their focus.
		var controls: Array[Control] = menu_controls
		if game.map_source_dialogs.visible:
			controls = []
			var active: Control = catalog_panel if catalog_canvas.visible else source_canvas.ui_control
			if active is BeatSaverPanel: controls.append(catalog_panel.item_list)
			for child in active.find_children("*", "BaseButton", true, false):
				if child.is_visible_in_tree() and not child.disabled: controls.append(child)
		var available: Array[Control] = []
		for control in controls:
			if control.is_visible_in_tree() and not (control is BaseButton and control.disabled): available.append(control)
		if available.is_empty(): return
		var index := available.find(get_viewport().gui_get_focus_owner())
		index = posmod(index + (1 if event.is_action_pressed("ui_right") else -1),available.size())
		available[index].grab_focus()
		get_viewport().set_input_as_handled()

func open_catalog_sources() -> void:
	if _local_upload_busy():
		cut_feedback("Wait for local upload cancellation to finish",0,false)
		return
	if lan_panel.visible: lan_panel.cancel_and_close()
	game.show_MapSourceDialogs(true)
	source_canvas.ui_control.show()
	_focus_first(source_canvas.ui_control)

func open_local_upload() -> void:
	if game.gamestate != game.gamestate_mapselection: return
	if catalog_panel._download_active or not catalog_panel.downloading.is_empty() or catalog_panel._install_thread != null:
		cut_feedback("Finish or cancel online downloads before local upload",0,false)
		return
	game.show_MapSourceDialogs(false)
	game.menu.song_preview.stop()
	game.highscore_keyboard._hide()
	lan_panel.show_import()
	for panel in panels: panel[1].hide()
	catalog_button.hide()
	upload_button.hide()

func _local_upload_busy() -> bool:
	if lan_panel == null or lan_panel.transport == null: return false
	var state: Dictionary = lan_panel.transport.status()
	return state.get("phase","disabled") != "disabled" or state.get("worker_active",false) or state.get("completion_pending",false)

func _local_upload_closed() -> void:
	if game.gamestate == game.gamestate_mapselection:
		upload_button.show()
		upload_button.grab_focus()

func catalog_closed() -> void:
	source_canvas._show()
	source_canvas.ui_control.show()
	_focus_first(source_canvas.ui_control)

func focus_online_keyboard() -> void:
	if not online_keyboard.visible: return
	for panel in panels:
		if online_keyboard.is_ancestor_of(panel[0]): panel[1].visible = true
	if not online_keyboard._keyboard._all_letter_buttons.is_empty():
		online_keyboard._keyboard._all_letter_buttons[0].grab_focus()

func _cancel() -> void:
	# Active modal wins over stale hidden menu state (e.g. Delete: Sure?).
	if lan_panel.visible:
		var address_popup: Window = lan_panel.address_picker.get_popup()
		if address_popup.visible: address_popup.hide()
		else: lan_panel.cancel_and_close()
		return
	if game.gamestate == game.gamestate_mapselection and game.menu.delete_button.text == "Sure?":
		game.menu.delete_button.text = "Delete"
		game.menu.delete_button.grab_focus()
		return
	if game.gamestate == game.gamestate_mapselection and online_keyboard.visible:
		online_keyboard._hide()
		catalog_panel.get_node("search").grab_focus()
		return
	if game.gamestate == game.gamestate_mapselection and game.map_source_dialogs.visible:
		if catalog_canvas.visible: catalog_panel._on_CloseButton_pressed()
		else:
			game.show_MapSourceDialogs(false)
			game.menu.songs_menu.grab_focus()
		return
	# B first dismisses an active original dropdown/color popup, not the whole menu.
	for control in layer.find_children("*","Control",true,false):
		if control is OptionButton or control is ColorPickerButton:
			var popup: Window = control.get_popup()
			if popup.visible:
				popup.hide()
				return
	if game.gamestate == game.gamestate_playing: game._transition_game_state(game.gamestate_paused)
	elif game.gamestate == game.gamestate_paused: game._unpause_button()
	elif game.gamestate == game.gamestate_settings:
		Settings.reload()
		game.settings_panel.set_controls_from_settings()
		game._on_settings_Panel_apply()
	elif game.gamestate == game.gamestate_newhighscore: game._transition_game_state(game.gamestate_mapcomplete)
	elif game.gamestate == game.gamestate_mapcomplete: game._main_menu_button()
	else:
		if game.highscore_keyboard.visible:
			game.highscore_keyboard._hide()
			game.menu._clean_search()
		game.menu.songs_menu.grab_focus()

func can_start() -> bool:
	if not Engine.has_singleton("NXMotion"): return true # Host regression does not synthesize device motion.
	return _can_start_motion(motion)

func _can_start_motion(source: Object) -> bool:
	source.refresh_controller_status()
	var left_ready: bool = source.is_ready("left")
	var right_ready: bool = source.is_ready("right")
	var problem := start_block_reason(source._motion_state.npads, left_ready, right_ready)
	if problem.is_empty():
		if (not left_ready or not right_ready) and source.has_method("record_start_diagnostic"):
			source.record_start_diagnostic("tracking_pending")
		return true
	if source.has_method("record_start_diagnostic"): source.record_start_diagnostic(problem)
	var now := Time.get_ticks_msec()
	# A missing or unavailable topology must not trap a player in the menu.
	# A second explicit confirmation can proceed; attached Handheld stays blocked.
	if problem != "Detach both Joy-Con from the console before starting":
		if now < _start_override_until_msec: return true
		if problem == _start_retry_reason and now < _start_retry_until_msec:
			_start_retry_reason = ""
			_start_override_until_msec = now + 120000
			return true
		_start_retry_reason = problem
		_start_retry_until_msec = now + 8000
		problem += "  |  A again to start"
	else:
		_start_retry_reason = ""
		_start_override_until_msec = 0
	cut_feedback(problem,0,false)
	feedback_until_msec = Time.get_ticks_msec() + 4000
	feedback.show()
	return false

func start_block_reason(npads: Array, left_ready: bool, right_ready: bool) -> String:
	# A live hand is positive evidence even if its pad metadata is incomplete.
	var left_connected := left_ready
	var right_connected := right_ready
	for pad in npads:
		if not pad is Dictionary: continue
		var style: String = pad.get("style", "")
		var connected: bool = pad.get("connected", false)
		if style == "Handheld" and (connected or pad.get("left_connected", false) or pad.get("right_connected", false)):
			return "Detach both Joy-Con from the console before starting"
		if not connected: continue
		if style == "JoyDual":
			left_connected = left_connected or bool(pad.get("left_connected", false))
			right_connected = right_connected or bool(pad.get("right_connected", false))
		elif style == "JoyLeft": left_connected = true
		elif style == "JoyRight": right_connected = true
	if not left_connected or not right_connected:
		return "Connect both Joy-Con"
	return ""

func cut_feedback(kind: String, points: int, success: bool) -> void:
	feedback.text = kind + ("  +%d" % points if points > 0 else "")
	feedback.modulate = Color(0.35,1,0.5) if success else Color(1,0.35,0.25)
	if kind == "OFF-ARROW": feedback.modulate = Color(1,0.8,0.25)
	last_feedback_msec = Time.get_ticks_msec()
	feedback_until_msec = last_feedback_msec + 1100
	flash.color = Color(feedback.modulate.r,feedback.modulate.g,feedback.modulate.b,0.07)

func timing_begin() -> void:
	timing_diagnostics.begin(game, control_mode)

func timing_spawn(note: Node) -> void:
	timing_diagnostics.identify(note)

func timing_event(kind: String, note: Node, side: int = -1, reason: String = "") -> void:
	timing_diagnostics.note_event(kind, game, note, side, reason, control_mode)

func timing_score(note: Node, side: int, details: Dictionary) -> void:
	timing_diagnostics.note_event("score", game, note, side, "", control_mode, details)

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		timing_diagnostics.shutdown()
		if saber_cam_receiver != null: saber_cam_receiver.stop()

func request_exit() -> void:
	timing_diagnostics.shutdown()
	if saber_cam_receiver != null: saber_cam_receiver.stop()
	if lan_panel != null: lan_panel.shutdown()
	motion.set_haptics_paused(true) # Do not let wall/overlap loops restart during exit.
	if motion.has_method("save_motion_diagnostics"): motion.save_motion_diagnostics("exit_request")
	set_process_input(false)
	for node in get_tree().root.find_children("*", "", true, false):
		if node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
			node.stop()
			node.stream = null
	await get_tree().create_timer(0.1).timeout
	get_tree().quit()

func _can_center_position() -> bool:
	return game.gamestate in [game.gamestate_playing, game.gamestate_paused] and Map.current_info != null and game.song_player.stream != null and not game._unpause_in_progress

func _gyro_pose_on() -> bool:
	return motion.has_method("set_gyro_pose_enabled") and motion.gyro_pose_enabled

func _recenter_direction_name() -> String:
	if recenter_direction == "auto":
		var waiting: bool = motion.auto_tilt_status("left") != "ready" or motion.auto_tilt_status("right") != "ready"
		if camera_input != null and not camera_visual_mode:
			waiting = camera_motion.sample("left",Time.get_ticks_msec()) == null or camera_motion.sample("right",Time.get_ticks_msec()) == null
		return "Auto tilt (waiting)" if waiting else "Auto tilt"
	return {"diagonal":"Diagonal","up":"Up","forward":"Forward","down":"Down"}[recenter_direction]

func _cycle_recenter_direction() -> void:
	recenter_direction = RECENTER_DIRECTIONS[(RECENTER_DIRECTIONS.find(recenter_direction)+1)%RECENTER_DIRECTIONS.size()]
	motion.set_auto_tilt_enabled(recenter_direction == "auto")
	_request_recenter()
	virtual_arm.reset(); shoulder_compensation.reset()
	rotation_history.clear()
	ready_frames = {"left":0,"right":0}
	revisions = {"left":-1,"right":-1}
	for saber in [game.left_saber,game.right_saber]:
		saber.set_swingcast_enabled(false)
		saber.controller.set_meta("switch_pose_valid", false)
		saber.controller.set_meta("switch_input_motion", false)
	_show_control_status("Center angle: " + _recenter_direction_name())

func _phone_connected() -> bool:
	return saber_cam_receiver != null and saber_cam_receiver.status().state == "connected"

func _request_recenter(side: String = "", manual: bool = false) -> Dictionary:
	if camera_input != null and not camera_visual_mode:
		camera_motion.poll(Time.get_ticks_msec())
		return camera_motion.request_recenter(side,recenter_direction,Time.get_ticks_msec())
	var result: Dictionary = motion.request_recenter(side)
	if not _phone_connected() and manual and side in ["left","right"] and side in result.get("completed",[]) and phone_was_active:
		# A disconnected phone must not turn manual recenter into a camera lock.
		phone_position[side] = null; phone_depth[side] = null
		phone_position_live[side] = false; phone_position_ids[side] = ""
	return result

func _recenter_input_frame(side: String = "left") -> Basis:
	if recenter_direction == "auto": return motion.get_auto_tilt_frame(side)
	# Mapper returns motion in the captured grip's LOCAL reference frame.
	# Fix the screen-right axis explicitly, including the upside-down case.
	if recenter_direction == "forward": return Basis(Vector3.RIGHT, -PI/2.0)
	if recenter_direction == "down": return Basis(Vector3.RIGHT, PI)
	return Basis.IDENTITY

func _recentered_orientation(relative: Basis, saber: LightSaber) -> Basis:
	if recenter_direction == "diagonal": return relative
	# First map the complete measured grip motion into the selected frame,
	# then compensate only the blade's local visual offset/trim. Keeping these
	# separate preserves yaw/pitch/roll and avoids a 180-degree roll ambiguity.
	var local_blade := saber.transform.basis.y.normalized()
	var axis := local_blade.cross(Vector3.UP)
	var sine := axis.length()
	var cosine := clampf(local_blade.dot(Vector3.UP), -1.0, 1.0)
	var alignment := Basis.IDENTITY
	# atan2 retains tiny offsets near the opposite direction. The from/to
	# quaternion's near-antipodal shortcut otherwise loses those trim offsets.
	if sine > 0.00000001: alignment = Basis(axis/sine, atan2(sine, cosine))
	elif cosine < 0.0: alignment = Basis(Vector3.RIGHT, PI)
	return _recenter_input_frame("left" if saber.type == 0 else "right") * relative * alignment

func _update_automatic_control_mode(camera_connected: bool) -> void:
	var desired := "camera" if camera_connected else "dynamic"
	if control_mode == desired: return
	control_mode = desired
	_sync_motion_diagnostics()
	virtual_arm.reset()
	shoulder_compensation.reset()
	rotation_history.clear()
	ready_frames = {"left":0,"right":0}
	# Keep the current neutral orientation; switching mapping is not recentering.
	# Invalidate both trajectories and seed after the new grip pose, then require
	# two fresh frames. This is not a stationary calibration gate.
	revisions = {"left":-1,"right":-1}
	camera_valid = {"left":false,"right":false}
	for saber in [game.left_saber,game.right_saber]:
		saber.set_swingcast_enabled(false)
		saber.controller.set_meta("switch_pose_valid", false)
		saber.controller.set_meta("switch_input_motion", false)
	if not camera_connected:
		# Disconnected/searching is immediately Dynamic, with no stale phone hold.
		phone_input = CameraInput.new()
		phone_position = {"left":null,"right":null}
		phone_depth = {"left":null,"right":null}
		phone_position_live = {"left":false,"right":false}
		phone_position_ids = {"left":"","right":""}
		position_origin = Vector2.ZERO
		position_center_pending = false
	elif camera_input == null:
		# The phone supplies head position; start at the fixed origin until a
		# valid head arrives instead of carrying over joystick displacement.
		body_x = 0.0; body_y = 0.0
		(game.get_node("XROrigin3D/XRCamera3D") as Camera3D).position = Vector3(0,1.45,CAMERA_DEFAULT_DEPTH)

func _show_control_status(text: String) -> void:
	control_status.text = text
	control_status_until_msec = Time.get_ticks_msec() + 1600
	control_status.show()

func _sync_motion_diagnostics() -> void:
	if not motion.has_method("set_diagnostic_context"): return
	var phase := "unknown"
	if game.gamestate == game.gamestate_playing: phase="playing"
	elif game.gamestate == game.gamestate_paused: phase="paused"
	elif game.gamestate in [game.gamestate_mapcomplete,game.gamestate_newhighscore]: phase="results"
	elif game.gamestate == game.gamestate_mapselection: phase="menu"
	elif game.gamestate == game.gamestate_settings: phase="settings"
	motion.set_diagnostic_context(control_mode,phase)
