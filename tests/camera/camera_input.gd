extends SceneTree
const CameraInput = preload("res://switch_adapter/camera_input.gd")
var failures: Array[String] = []
var checks := 0
func check(value: bool, name: String) -> void:
	checks += 1
	if not value: failures.append(name)
func _initialize() -> void:
	var input = CameraInput.new()
	var hand := {"position":[0.2,0.3],"direction":[0,1],"age_ms":90,"eligible":true,"continuity":"1/1"}
	var f := {"version":2,"session":"one","sequence":1,"state_time":10,"sent_at":1000,"left":hand}
	check(input.ingest(f,1000,1000), "valid processed frame")
	check(input.point("left",1001).is_equal_approx(Vector2(0.8,0.3)), "mirror exactly once")
	check(input.point("right",1001) == null, "missing hand")
	check(input.can_hit("left",1001), "fresh observation can cut")
	check(input.point("left",1101) == null, "missing stream expires despite fresh observation")
	check(not input.ingest(f,1010,1000), "duplicate packet")
	var bad := f.duplicate(true); bad.sequence=2
	bad.left.position=[2,0.3]
	check(not input.ingest(bad,1010,1000), "out of bounds")
	check(input.last_sequence==1, "invalid packet cannot refresh age or sequence")
	bad=f.duplicate(true);bad.sequence=2;bad.left.direction=[0,0]
	check(not input.ingest(bad,1010,1000), "reject degenerate direction")
	bad=f.duplicate(true);bad.sequence=2;bad.left.eligible="yes"
	check(not input.ingest(bad,1010,1000), "reject nonboolean eligibility")
	bad=f.duplicate(true);bad.sequence=2;bad.left.age_ms=251
	check(not input.ingest(bad,1010,1000), "stale sample cannot claim hit eligibility")
	bad.left.eligible=false
	check(input.ingest(bad,1010,1000), "display-only prediction accepted")
	check(input.point("left",1020)!=null and not input.can_hit("left",1020), "display and cuts separated")
	check(input.point("left",1110)==null, "capture age is never extended")
	bad.sequence=3;bad.left.age_ms=10
	check(not input.ingest(bad,1020,1000.2), "reject queued UDP packets")
	check(not input.ingest(bad,1020,999), "reject future wall clock")
	bad.state_time=9
	check(not input.ingest(bad,1020,1000), "reject reversed display time")
	var fresh := f.duplicate(true);fresh.session="two"
	check(input.ingest(fresh,1020,1000), "new session")
	f.sequence=4
	check(not input.ingest(f,1030,1000), "retired session cannot return")
	fresh.sequence=2;fresh.left=null
	check(input.ingest(fresh,1040,1000) and input.point("left",1040)==null, "explicit absence clears immediately")
	var positions = CameraInput.new()
	var separated := {"version":3,"mode":"position","session":"independent","sequence":1,"state_time":1,"sent_at":1000,
		"left":{"position":[2,0.3],"age_ms":20,"eligible":true,"continuity":"left/1"},
		"right":{"position":[0.8,0.4],"age_ms":300,"eligible":true,"continuity":"right/1"},
		"head":{"position":[0.5,0.7],"age_ms":20}}
	check(positions.ingest(separated,1000,1000),"one invalid v3 point does not reject independent observations")
	check(positions.point("left",1000)==null and positions.point("right",1000)!=null and positions.point("head",1000)!=null,"invalid limb is isolated and eligibility does not gate 300ms positions")
	check(positions.point("right",1049)!=null and positions.point("right",1051)==null,"position lifetime uses actual acquisition age")
	check(positions.point("head",1120)!=null,"v3 stream is not discarded after only 100ms")

	print("CAMERA_INPUT_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
