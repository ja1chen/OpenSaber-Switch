extends SceneTree
var checks := 0
var failures: Array[String] = []
func check(value: bool,label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: _run.call_deferred()
func trigger(axis: JoyAxis) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = 1.0
	Input.parse_input_event(event)
	await process_frame
	event = InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = 0.0
	Input.parse_input_event(event)
	await process_frame
func _run() -> void:
	var settings = root.get_node("Settings")
	settings.player_height_offset = 0.2
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.2).timeout
	var camera = game.get_node("XROrigin3D/XRCamera3D")
	check(is_equal_approx(game.xr_origin.position.y,0.2),"saved height survives Switch setup")
	check(is_equal_approx(camera.global_position.y,1.65),"saved height affects world camera")
	settings.player_height_offset = -0.15
	await physics_frame
	await physics_frame
	check(is_equal_approx(camera.global_position.y,1.30),"live height remains effective after body updates")
	settings.player_height_offset = 0.0
	check(game.settings_panel.spectator_view_control.disabled and game.settings_panel.spectator_hud_control.disabled,"separate-window controls honestly unavailable")
	check(game.settings_panel.spectator_view_control.text.contains("unavailable on Switch"),"unavailable second-window option explains platform limit")
	game.menu.song_preview.stop()
	game.song_player.stop()
	game.left_saber._show()
	game.right_saber._show()
	await create_timer(1.7).timeout
	check(game.left_saber.is_extended() and game.right_saber.is_extended(),"original saber extension available")
	await trigger(JOY_AXIS_TRIGGER_LEFT)
	await create_timer(1.7).timeout
	check(not game.left_saber.is_extended() and game.right_saber.is_extended(),"ZL sheaths only left")
	await trigger(JOY_AXIS_TRIGGER_RIGHT)
	await create_timer(1.7).timeout
	check(not game.left_saber.is_extended() and not game.right_saber.is_extended(),"ZR sheaths only right")
	await trigger(JOY_AXIS_TRIGGER_LEFT)
	await create_timer(1.7).timeout
	check(game.left_saber.is_extended() and not game.right_saber.is_extended(),"ZL extends only left")
	await trigger(JOY_AXIS_TRIGGER_RIGHT)
	await create_timer(1.7).timeout
	check(game.left_saber.is_extended() and game.right_saber.is_extended(),"ZR extends only right")
	var original_stream = game.song_player.stream
	game.song_player.stream = game.menu.song_preview.stream
	game.song_player.play()
	await trigger(JOY_AXIS_TRIGGER_LEFT)
	await create_timer(0.2).timeout
	check(game.left_saber.is_extended(),"sheathing disabled while song plays, as upstream")
	game.song_player.stop()
	game.song_player.stream = original_stream
	print("RESTORED_CONTROLS "+JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	game.get_node("SwitchAdapter").request_exit()
