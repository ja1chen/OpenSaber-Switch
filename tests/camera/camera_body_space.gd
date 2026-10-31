extends SceneTree
const CameraInput = preload("res://switch_adapter/camera_input.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)
func packet(sequence: int, x: float = -0.3, y: float = 1.05) -> Dictionary:
	return {"version":4,"mode":"position","session":"body","sequence":sequence,"state_time":sequence,"sent_at":10,
		"game_space":{"epoch":1,"revision":1},
		"head":{"position":[0.0,0.0],"age_ms":20},
		"left":{"position":[x,y],"age_ms":20,"eligible":true,"continuity":"left/1"}}
func _initialize() -> void:
	var input = CameraInput.new()
	for index in 5:
		var point: Vector2 = [Vector2(-0.3,1.05),Vector2(-0.06,1.05),Vector2(0.16,1.05),Vector2(-2,3),Vector2(0.2,-0.3)][index]
		check(input.ingest(packet(index+1,point.x,point.y),100,10),"accept processed game-plane coordinates")
		check(input.uses_game_space() and input.point("left",100).is_equal_approx(point),"consumer neither mirrors nor rescales sender coordinates")
		check(input.point("head",100)==Vector2.ZERO,"sender's calibrated head stays at zero")
	var missing := packet(6,0.8); missing.head = null
	check(input.ingest(missing,110,10),"head loss does not block the final hand coordinate")
	check(input.point("left",110).is_equal_approx(Vector2(0.8,1.05)),"hand remains independent without face metadata")
	check(input.point("left",461)==null,"final coordinates retain the existing observation age limit")
	var revision := packet(7); revision.game_space.revision = 2
	var original_identity: String = input.space_identity()
	input.ingest(revision,120,10)
	check(input.mapping_revision==2 and input.space_identity()==original_identity,"continuity change resets collision history without changing coordinate origin")
	var replacement := packet(8); replacement.game_space.epoch = 2
	input.ingest(replacement,130,10)
	check(input.space_identity()!=original_identity and input.point("left",130).is_equal_approx(Vector2(-0.3,1.05)),"new sender geometry is applied immediately without local calibration")
	var consumer = CameraInput.new()
	consumer.apply_validated_snapshot({"frame":replacement,"received":130,"transit_ms":0})
	check(consumer.point("left",130).is_equal_approx(Vector2(-0.3,1.05)),"worker snapshot needs no main-thread normalization")
	check(consumer.space_identity()==input.space_identity(),"worker and game share sender coordinate identity")
	var bad := packet(9); bad.left.position[0] = NAN
	check(input.ingest(bad,140,10) and input.point("left",140)==null and input.point("head",140)!=null,"invalid limb still does not discard an independent valid head")
	bad = packet(10); bad.game_space.epoch = 1.5
	check(not input.ingest(bad,150,10),"existing integer epoch constraint applies to processed coordinates")
	var legacy := packet(11); legacy.version = 3; legacy.erase("game_space")
	legacy.left.position = [0.2,0.6]; legacy.head.position = [0.5,0.75]
	legacy.body_space = {"aspect":0.75,"epoch":1,"head_height":0.1,"age_ms":20,"continuity":"face"}
	check(input.ingest(legacy,160,10) and not input.uses_game_space(),"older senders retain basic image-coordinate input")
	check(input.point("left",160).is_equal_approx(Vector2(0.8,0.6)),"legacy face metadata does not run distance compensation on the game")
	print("CAMERA_BODY_SPACE_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
