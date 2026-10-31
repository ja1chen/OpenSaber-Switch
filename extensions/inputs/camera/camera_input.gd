extends RefCounted
## Local presentation samples, with separate collision eligibility and capture ages.
const PORT := 26778
const STREAM_TIMEOUT_MS := 100
const DISPLAY_TIMEOUT_MS := 350
const HIT_TIMEOUT_MS := 250
var socket := PacketPeerUDP.new()
var frame := {}
var last_received := 0
var transit_ms := 0
var last_sequence := -1
var session := ""
var retired_sessions: Array[String] = []
var listening := false
var mapping_revision := 0
var _space_identity := ""
var _head_height := 0.0
var _space_origin := Vector2.ZERO
var _space_ready := false
var _scale_continuity := ""

func start(port: int = PORT) -> Error:
	var err := socket.bind(port, "127.0.0.1")
	listening = err == OK
	return err

func _number(value: Variant, low: float, high: float) -> bool:
	return (value is float or value is int) and is_finite(value) and value >= low and value <= high

func _point(value: Variant) -> bool:
	return value is Array and value.size() == 2 and _number(value[0], 0, 1) and _number(value[1], 0, 1)

func _body_space(value: Variant) -> bool:
	if not value is Dictionary or not _number(value.get("aspect"),0.25,4.0): return false
	if not _number(value.get("epoch"),0,9007199254740991.0) or value.epoch != floor(value.epoch): return false
	if value.get("head_height") == null:
		return value.get("age_ms") == null and value.get("continuity") == null
	return _number(value.head_height,0.025,0.6) and _number(value.get("age_ms"),0,DISPLAY_TIMEOUT_MS) and value.get("continuity") is String and value.continuity.length() > 0 and value.continuity.length() <= 128

func ingest(data: Variant, now: int, wall_now: float = Time.get_unix_time_from_system()) -> bool:
	if not data is Dictionary or not _number(data.get("version"), 2, 3): return false
	if data.version != floor(data.version): return false
	if data.version == 3 and data.get("mode") != "position": return false
	if not data.get("session") is String or data.session.length() < 1 or data.session.length() > 64: return false
	if data.session != session and data.session in retired_sessions: return false
	if not _number(data.get("sequence"), 0, 9007199254740991.0): return false
	if data.sequence != floor(data.sequence): return false
	if data.session == session and data.sequence <= last_sequence: return false
	if not _number(data.get("state_time"), 0, 9007199254740.0): return false
	if data.session == session and data.state_time < frame.get("state_time", 0): return false
	if not _number(data.get("sent_at"), 0, 9007199254740.0): return false
	# Same-host wall time bounds UDP queue age; capture ages remain monotonic durations.
	var transport := (wall_now - float(data.sent_at)) * 1000.0
	if transport < -10 or transport > (DISPLAY_TIMEOUT_MS if data.version == 3 else STREAM_TIMEOUT_MS): return false
	if data.get("body_space") != null and (data.version != 3 or not _body_space(data.body_space)): return false
	var accepted: Dictionary = data.duplicate(true)
	for side in ["left", "right", "head"]:
		var value: Variant = data.get(side)
		if value != null and not _valid_sample(value,side,int(data.version)):
			if data.version == 2: return false
			# A malformed limb is absent, not a reason to discard the other limbs/head.
			accepted[side] = null
	if data.session != session:
		if not session.is_empty(): retired_sessions.push_back(session)
		if retired_sessions.size() > 16: retired_sessions.pop_front()
		session = data.session
	frame = accepted
	last_sequence = int(data.sequence)
	last_received = now
	transit_ms = ceili(maxf(0, transport))
	_update_body_space(now)
	return true

func _valid_sample(value: Variant, side: String, version: int) -> bool:
	if not value is Dictionary or not _point(value.get("position")): return false
	if not _number(value.get("age_ms"),0,DISPLAY_TIMEOUT_MS): return false
	if side == "head": return true
	if version == 2:
		var direction: Variant = value.get("direction")
		if not direction is Array or direction.size() != 2: return false
		if not _number(direction[0],-1,1) or not _number(direction[1],-1,1): return false
		if absf(Vector2(direction[0],direction[1]).length()-1) > 0.01: return false
	elif value.get("direction") != null: return false
	if not value.get("eligible") is bool: return false
	if not value.get("continuity") is String or value.continuity.length() < 1 or value.continuity.length() > 128: return false
	return version == 3 or not value.eligible or value.age_ms <= HIT_TIMEOUT_MS

func uses_body_space() -> bool:
	return frame.get("body_space") != null and _space_ready

## The receiver worker has already validated transport, timestamps and payload.
## Keep calibration on this consumer when it adopts the newest worker snapshot.
func apply_validated_snapshot(snapshot: Dictionary) -> void:
	frame = snapshot.frame
	session = str(snapshot.frame.session)
	last_sequence = int(snapshot.frame.sequence)
	last_received = int(snapshot.received)
	transit_ms = int(snapshot.transit_ms)
	_update_body_space(Time.get_ticks_msec())

func _frame_space_identity() -> String:
	if frame.is_empty(): return ""
	if frame.get("body_space") == null: return session+"/image"
	return session+"/body/"+str(int(frame.body_space.epoch))+"/"+str(float(frame.body_space.aspect))

func space_identity() -> String:
	var identity := _frame_space_identity()
	if identity.is_empty(): return identity
	return identity+("/scaled" if uses_body_space() else "/image")

func _height_units(point: Vector2) -> Vector2:
	return Vector2((point.x-0.5)*float(frame.body_space.aspect),point.y-0.5)/_head_height

func _update_body_space(now: int) -> void:
	var identity := _frame_space_identity()
	if identity != _space_identity:
		_space_identity = identity; _space_ready = false; _head_height = 0.0; _scale_continuity = ""
		mapping_revision += 1
	if frame.get("body_space") == null: return
	var space: Dictionary = frame.body_space
	var elapsed := maxi(0,now-last_received)+transit_ms
	if elapsed > DISPLAY_TIMEOUT_MS or space.get("head_height") == null or float(space.age_ms)+elapsed > DISPLAY_TIMEOUT_MS: return
	# Initial centering uses the head, never where either wrist happens to be.
	var head: Variant = sample("head",now)
	if not _space_ready and (head == null or float(head.age_ms)+elapsed > DISPLAY_TIMEOUT_MS): return
	_head_height = float(space.head_height)
	if not _space_ready:
		_space_origin = _height_units(point("head",now))
		_space_ready = true
	if _scale_continuity != space.continuity:
		_scale_continuity = space.continuity; mapping_revision += 1

func body_point(side: String, now: int) -> Variant:
	var image_point: Variant = point(side,now)
	if not uses_body_space() or not _space_ready or image_point == null: return null
	# Missing faces freeze the last qualified scale, not the independent wrist input.
	return _height_units(image_point)-_space_origin

func poll(now: int) -> void:
	if not listening: return
	for _i in range(mini(socket.get_available_packet_count(), 128)):
		var packet := socket.get_packet()
		if packet.size() <= 4096:
			ingest(JSON.parse_string(packet.get_string_from_utf8()), now)

func sample(side: String, now: int) -> Variant:
	if frame.is_empty() or now < last_received: return null
	var timeout := DISPLAY_TIMEOUT_MS if frame.version == 3 else STREAM_TIMEOUT_MS
	if now-last_received+transit_ms > timeout: return null
	var value: Variant = frame.get(side)
	if value == null or value.age_ms + now - last_received + transit_ms > DISPLAY_TIMEOUT_MS: return null
	return value

func point(side: String, now: int) -> Variant:
	var value: Variant = sample(side, now)
	if value == null: return null
	return Vector2(1.0 - float(value.position[0]), float(value.position[1]))

func can_hit(side: String, now: int) -> bool:
	var value: Variant = sample(side, now)
	return value != null and value.get("eligible", false) and value.age_ms + now - last_received + transit_ms <= HIT_TIMEOUT_MS
