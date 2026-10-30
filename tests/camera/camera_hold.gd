extends SceneTree
const CameraInput = preload("res://switch_adapter/camera_input.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name)
func packet(seq: int, eligible: bool = true, continuity: String = "1/1") -> Dictionary:
	return {"version":2,"session":"test","sequence":seq,"state_time":seq,"sent_at":Time.get_unix_time_from_system(),
		"left":{"position":[0.2,0.7],"direction":[1,0],"age_ms":90,"eligible":eligible,"continuity":continuity}}
func _initialize() -> void:
	call_deferred("exercise")
func exercise() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(3.0).timeout
	var bridge = game.get_node("SwitchAdapter")
	bridge.camera_visual_mode = true
	var input = CameraInput.new();bridge.camera_input=input
	check(input.ingest(packet(1),Time.get_ticks_msec()), "accept tracked palm")
	bridge._camera_physics(1.0/60.0);bridge._camera_physics(1.0/60.0)
	check(game.left_saber.visible, "tracked palm displayed")
	check(game.left_controller.get_meta("switch_pose_valid",false), "tracked palm cuts enabled")
	var blade: Vector3 = game.left_controller.transform.basis * game.left_saber.transform.basis.y.normalized()
	check(blade.dot(Vector3.LEFT)>0.99, "mirrored palm direction controls actual blade")
	check(input.ingest(packet(2,false),Time.get_ticks_msec()), "accept display-only prediction")
	bridge._camera_physics(1.0/60.0)
	check(game.left_saber.visible, "prediction stays visible")
	check(not game.left_controller.get_meta("switch_pose_valid",true), "prediction cannot cut")
	check(input.ingest(packet(3,true,"1/2"),Time.get_ticks_msec()), "reacquisition")
	bridge._camera_physics(1.0/60.0)
	check(not game.left_controller.get_meta("switch_pose_valid",true), "new continuity resets sweep")
	bridge._camera_physics(1.0/60.0)
	check(game.left_controller.get_meta("switch_pose_valid",false), "continuous observation resumes cuts")
	await create_timer(0.13).timeout
	bridge._camera_physics(1.0/60.0)
	check(not game.left_saber.visible, "sender stop expires without a second hold")
	check(not game.left_controller.get_meta("switch_pose_valid",true), "sender stop disables cuts")
	var absent=packet(4);absent.left=null
	check(input.ingest(absent,Time.get_ticks_msec()), "accept absence")
	bridge._camera_physics(1.0/60.0)
	check(not game.left_saber.visible, "absence stays hidden")
	print("CAMERA_HOLD_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free();quit(0 if failures.is_empty() else 1)
