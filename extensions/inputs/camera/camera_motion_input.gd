extends RefCounted
## macOS Joy-Con orientation, delivered independently of camera inference.
## Quaternion axes follow the reference SDL x/-z/y upright grip convention.
const PORT := 26779
const TIMEOUT_MS := 250
var socket := PacketPeerUDP.new()
var listening := false
var session := ""
var last_sequence := -1
var retired: Array[String] = []
var hands := {}
var revisions := {"left":0,"right":0}
var centers := {"left":0,"right":0}
var references := {}
var frames := {}
var pending_tilt := {}

func start(port: int = PORT) -> Error:
	var err := socket.bind(port,"127.0.0.1")
	listening = err == OK
	return err
func _number(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and is_finite(value) and value>=low and value<=high
func _integer(value: Variant) -> bool:
	return _number(value,0,9007199254740991.0) and value==floor(value)
func ingest(data: Variant, now: int, wall_now: float = Time.get_unix_time_from_system()) -> bool:
	if not data is Dictionary or data.get("version")!=1 or data.get("side") not in ["left","right"]: return false
	if not data.get("session") is String or data.session.is_empty() or data.session.length()>64: return false
	if data.session!=session and data.session in retired: return false
	if not _integer(data.get("sequence")) or not _integer(data.get("generation")) or not _integer(data.get("recenter")): return false
	if data.session==session and data.sequence<=last_sequence: return false
	if not _number(data.get("sent_at"),0,9007199254740.0) or not data.get("valid") is bool: return false
	var transit := (wall_now-float(data.sent_at))*1000.0
	if transit < -10 or transit>100: return false
	if data.valid:
		if not _number(data.get("age_ms"),0,TIMEOUT_MS): return false
		var q: Variant = data.get("quaternion")
		var a: Variant = data.get("acceleration")
		if not q is Array or q.size()!=4 or not a is Array or a.size()!=3: return false
		for n in q:
			if not _number(n,-1,1): return false
		for n in a:
			if not _number(n,-200,200): return false
		if absf(Quaternion(q[0],q[1],q[2],q[3]).length()-1.0)>0.01: return false
	if data.session!=session:
		if not session.is_empty(): retired.append(session)
		if retired.size()>16: retired.pop_front()
		invalidate();hands.clear();centers={"left":0,"right":0};session=data.session
	last_sequence=int(data.sequence)
	var side: String = data.side
	if hands.has(side) and (hands[side].generation!=data.generation or not data.valid): invalidate(side)
	var value: Dictionary = data.duplicate(true)
	value["received"]=now
	value["transit"]=ceili(maxf(0,transit))
	hands[side]=value
	return true
func poll(now: int) -> void:
	if not listening: return
	for _i in range(mini(socket.get_available_packet_count(),256)):
		var packet:=socket.get_packet()
		if packet.size()<=2048: ingest(JSON.parse_string(packet.get_string_from_utf8()),now)
func sample(side: String, now: int) -> Variant:
	var value: Variant = hands.get(side)
	if value==null or not value.valid or now<value.received or now-value.received+value.transit>100 or value.age_ms+now-value.received+value.transit>TIMEOUT_MS:
		if references.has(side): invalidate(side)
		return null
	return value
func invalidate(side: String = "") -> void:
	for hand in ["left","right"] if side.is_empty() else [side]:
		references.erase(hand);frames.erase(hand);pending_tilt.erase(hand);revisions[hand]+=1
func _basis(value: Dictionary) -> Basis:
	var q: Array=value.quaternion
	return Basis(Quaternion(q[0],q[1],q[2],q[3]).normalized())
func request_recenter(side: String, mode: String, now: int) -> Dictionary:
	var result: Dictionary={"completed":[],"started":[],"blocked":{}}
	for hand in ["left","right"] if side.is_empty() else [side]:
		var value: Variant=sample(hand,now)
		if value==null:
			invalidate(hand);result.blocked[hand]="NO FRESH IMU";continue
		references[hand]=_basis(value)
		var frame:=Basis.IDENTITY
		pending_tilt.erase(hand)
		if mode=="auto":
			var a: Array=value.acceleration
			var up:=Vector3(a[0],a[1],a[2])
			# SDL SI acceleration uses the reference adapter's positive-up convention.
			if up.length()>0.0001 and Vector2(up.y,up.z).length()>0.0001:
				frame=Basis(Vector3.RIGHT,atan2(-up.z,up.y))
			else:
				frame=frames.get(hand,Basis(Vector3.RIGHT,-PI/2.0));pending_tilt[hand]=true
		elif mode=="forward": frame=Basis(Vector3.RIGHT,-PI/2.0)
		elif mode=="down": frame=Basis(Vector3.RIGHT,PI)
		frames[hand]=frame;revisions[hand]+=1
		result.completed.append(hand);result.started.append(hand)
	return result
func consume_recenter(side: String) -> bool:
	var value: Variant=hands.get(side)
	if value==null: return false
	var count:=int(value.recenter)
	var changed: bool=count>int(centers[side])
	centers[side]=count
	return changed
func orientation(side: String, mode: String, local_blade: Vector3, now: int) -> Variant:
	var value: Variant=sample(side,now)
	if value==null: return null
	if not references.has(side): request_recenter(side,mode,now)
	elif mode=="auto" and pending_tilt.get(side,false):
		var a: Array=value.acceleration
		if Vector2(a[1],a[2]).length()>0.0001: request_recenter(side,mode,now)
	var relative: Basis=references[side].inverse()*_basis(value)
	if mode=="diagonal": return relative
	var blade:=local_blade.normalized()
	var axis:=blade.cross(Vector3.UP)
	var sine:=axis.length()
	var cosine:=clampf(blade.dot(Vector3.UP),-1,1)
	var alignment:=Basis.IDENTITY
	if sine>0.00000001: alignment=Basis(axis/sine,atan2(sine,cosine))
	elif cosine<0: alignment=Basis(Vector3.RIGHT,PI)
	return frames[side]*relative*alignment
func side_status(side: String, now: int) -> Dictionary:
	var ready: bool=sample(side,now)!=null
	return {"ready":ready,"revision":revisions[side],"status":"IMU READY" if ready else "NO FRESH IMU"}
