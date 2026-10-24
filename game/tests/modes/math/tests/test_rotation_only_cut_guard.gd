extends SceneTree
const Guard = preload("res://rotation_only_cut_guard.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func _initialize() -> void:
	var tip := Vector3(0,1.255,0)
	var rotated := Basis(Vector3.RIGHT,.1)
	var good: Dictionary=Guard.sample(rotated,Basis.IDENTITY,tip,.016,false)
	check(good.valid and good.allowed and good.speed>0.2,"real tip rotation qualifies")
	check(not Guard.sample(rotated,Basis.IDENTITY,tip,.016,true).allowed,"discontinuity cannot cut")
	check(not Guard.sample(Basis.IDENTITY,Basis.IDENTITY,tip,.016,false).allowed,"stationary orientation cannot cut")
	check(not Guard.sample(Basis(Vector3.RIGHT,.0004),Basis.IDENTITY,tip,.016,false).allowed,"microturn cannot gain synthetic tail speed")
	check(not Guard.sample(Basis(Vector3.UP,1.2),Basis.IDENTITY,tip,.016,false).allowed,"blade-axis twist with unmoving tip cannot cut")
	check(Guard.sample(Basis(Vector3.UP,.2),Basis.IDENTITY,Vector3(.1,1.255,0),.016,false).allowed,"actual off-axis tip offset preserved")
	check(not Guard.sample(rotated,Basis.IDENTITY,Vector3.ZERO,.016,false).allowed,"zero lever arm no speed")
	for dt: float in [0.0,-0.1,INF,NAN,.100001]:
		var r: Dictionary=Guard.sample(rotated,Basis.IDENTITY,tip,dt,false)
		check(not r.valid and not r.allowed and r.speed==0.0,"invalid dt fails closed")
	for bad: Basis in [Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO),Basis.IDENTITY.scaled(Vector3(-1,1,1)),Basis.IDENTITY.scaled(Vector3(1,2,1)),Basis(Vector3(NAN,0,0),Vector3.UP,Vector3.BACK)]:
		check(not Guard.sample(bad,Basis.IDENTITY,tip,.016,false).valid,"bad current basis")
		check(not Guard.sample(rotated,bad,tip,.016,false).valid,"bad previous basis")
	check(not Guard.sample(rotated,Basis.IDENTITY,Vector3(INF,0,0),.016,false).valid,"bad local tip")
	# Threshold straddling using the exact chord equation, not angular speed*r.
	for speed: float in [.199,.201]:
		var angle := 2.0*asin(speed*.016/(2.0*tip.length()))
		var r: Dictionary=Guard.sample(Basis(Vector3.RIGHT,angle),Basis.IDENTITY,tip,.016,false)
		check(absf(r.speed-speed)<.00001 and r.allowed==(speed>.2),"threshold chord")
	# General offsets, basis frames and twists use actual vectors.
	for i in range(100):
		var prior := Basis(Vector3.UP,float(i)*.031)
		var current := Basis(Vector3.RIGHT,.02)*prior
		var actual_tip := Vector3(.07,.8,-.13)
		var expected: float=(current*actual_tip-prior*actual_tip).length()/.02
		var r: Dictionary=Guard.sample(current,prior,actual_tip,.02,false)
		check(absf(r.speed-expected)<.000001,"actual local tip matches exact geometry")
		var frame := Basis(Vector3.FORWARD,.73)
		var reframed: Dictionary=Guard.sample(frame*current,frame*prior,actual_tip,.02,false)
		check(absf(r.speed-reframed.speed)<.00002,"common reference rotation invariant")
	# At constant angular velocity, each dt measures its own chord; closely agrees
	# across frame rates, but do not claim exact equality of chord and arc speeds.
	var speeds: Array[float]=[]
	for hz: int in [30,60,120]:
		var dt := 1.0/hz
		var r: Dictionary=Guard.sample(Basis(Vector3.RIGHT,dt),Basis.IDENTITY,tip,dt,false)
		check(r.allowed,"normal swing qualifies at each rate")
		speeds.append(r.speed)
	check(absf(speeds[0]-speeds[2])<.0001,"30/120 small-angle chord agreement")
	print(JSON.stringify({"suite":"rotation_only_cut_guard","checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
