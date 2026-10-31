extends SceneTree
const CameraInput = preload("res://switch_adapter/camera_input.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)
func packet(sequence: int, height: float, aspect: float = 0.75, wrist: float = 1.5) -> Dictionary:
	# Project the same body at different distances and image aspect ratios.
	return {"version":3,"mode":"position","session":"body","sequence":sequence,"state_time":sequence,"sent_at":10,
		"body_space":{"aspect":aspect,"epoch":1,"head_height":height,"age_ms":20,"continuity":"head/1"},
		"head":{"position":[0.5+height*0.25/aspect,0.5+height*1.5],"age_ms":20},
		"left":{"position":[0.5+height*(0.25+wrist)/aspect,0.5-height*0.5],"age_ms":20,"eligible":true,"continuity":"left/1"}}
func _initialize() -> void:
	for aspect in [9.0/16.0,0.75,4.0/3.0,16.0/9.0]:
		var input = CameraInput.new()
		for index in 3:
			var height: float = [0.12,0.06,0.15][index]
			check(input.ingest(JSON.parse_string(JSON.stringify(packet(index+1,height,aspect))),100,10),"accept body projection at different distance/aspect")
			check(input.body_point("left",100).distance_to(Vector2(-1.5,-2.0)) < 0.00001,"wrist/head ratio is invariant under distance and aspect")
			check(input.body_point("head",100).length() < 0.00001,"distance alone does not move the view")
	for initial_wrist in [0.2,1.5,2.0]:
		var initial = CameraInput.new()
		initial.ingest(packet(1,0.1,0.75,initial_wrist),100,10)
		check(is_equal_approx(initial.body_point("left",100).x,-initial_wrist),"initial calibration does not assume a resting wrist pose")
	var head_only = CameraInput.new(); head_only.ingest(packet(1,0.12),100,10)
	var moved_head := packet(2,0.12); moved_head.head.position[0] -= 0.05
	head_only.ingest(moved_head,100,10)
	check(head_only.body_point("head",100).length() > 0.1,"head may move away from its initial reference")
	check(head_only.body_point("left",100).distance_to(Vector2(-1.5,-2)) < 0.00001,"head translation alone does not drag a stationary wrist")
	var input = CameraInput.new()
	check(input.ingest(packet(1,0.12),100,10),"initial face scale")
	check(input.ingest(packet(2,0.12,0.75,0.3),100,10),"hands may approach")
	check(is_equal_approx(input.body_point("left",100).x,-0.3),"close hands are not forced to a fixed span")
	check(input.ingest(packet(3,0.12,0.75,-0.8),100,10),"hand may cross body center")
	check(is_equal_approx(input.body_point("left",100).x,0.8),"crossed hand remains across center")
	var missing := packet(4,0.12); missing.head = null
	missing.body_space = {"aspect":0.75,"epoch":1}
	check(input.ingest(missing,110,10),"face may be absent while wrists are fresh")
	check(input.body_point("left",110).distance_to(Vector2(-1.5,-2)) < 0.00001,"missing face freezes scale without blocking wrists")
	check(input.body_point("left",461) == null,"cached scale cannot keep stale wrist observations alive")
	var old := packet(5,0.2); old.body_space.age_ms = 300
	check(input.ingest(old,120,10),"old scale does not invalidate fresh independent wrists")
	check(absf(input.body_point("left",120).x+1.5)<0.00001,"scale and head share the 350ms position age window")
	var bad := packet(6,0.12); bad.body_space.head_height = 0
	check(not input.ingest(bad,130,10),"reject zero divisor")
	bad.body_space.head_height = 0.0001
	check(not input.ingest(bad,130,10),"reject unbounded scale gain")
	bad = packet(6,0.12); bad.body_space.aspect = NAN
	check(not input.ingest(bad,130,10),"reject nonfinite aspect")
	bad = packet(6,0.12); bad.body_space.epoch = 1.5
	check(not input.ingest(bad,130,10),"reject fractional geometry epoch")
	bad = packet(6,0.12); bad.body_space.head_height = null
	check(not input.ingest(bad,130,10),"reject partial scale metadata")
	var replacement := packet(6,0.12); replacement.body_space = {"aspect":0.75,"epoch":2}
	check(input.ingest(replacement,140,10) and input.body_point("left",140) == null,"new geometry cannot reuse an old scale")
	check(not input.uses_body_space() and input.point("left",140)!=null,"missing scale leaves image position updates available")
	var recovered := packet(7,0.12); recovered.body_space.epoch = 2
	check(input.ingest(recovered,150,10) and input.body_point("left",150) != null,"new geometry can calibrate without wrist pose instructions")
	var session := packet(1,0.12); session.session = "next"; session.body_space = {"aspect":0.75,"epoch":1}
	check(input.ingest(session,160,10) and input.body_point("left",160) == null,"new session cannot inherit old calibration")
	var legacy := packet(2,0.12); legacy.session = "next"; legacy.erase("body_space")
	check(input.ingest(legacy,170,10) and not input.uses_body_space() and input.point("left",170) != null,"older v3 clients keep the legacy image mapping")
	print("CAMERA_BODY_SPACE_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
