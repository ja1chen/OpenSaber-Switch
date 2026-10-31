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

func start(port: int = PORT) -> Error:
	var err := socket.bind(port, "127.0.0.1")
	listening = err == OK
	return err

func _number(value: Variant, low: float, high: float) -> bool:
	return (value is float or value is int) and is_finite(value) and value >= low and value <= high

func _point(value: Variant, version: int) -> bool:
	var low := -INF if version == 4 else 0.0
	var high := INF if version == 4 else 1.0
	return value is Array and value.size() == 2 and _number(value[0],low,high) and _number(value[1],low,high)

func _game_space(value: Variant) -> bool:
	if not value is Dictionary: return false
	for field in ["epoch","revision"]:
		if not _number(value.get(field),0,9007199254740991.0) or value[field] != floor(value[field]): return false
	return true

func ingest(data: Variant, now: int, wall_now: float = Time.get_unix_time_from_system()) -> bool:
	if not data is Dictionary or not _number(data.get("version"), 2, 4): return false
	if data.version != floor(data.version): return false
	if data.version >= 3 and data.get("mode") != "position": return false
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
	if transport < -10 or transport > (DISPLAY_TIMEOUT_MS if data.version >= 3 else STREAM_TIMEOUT_MS): return false
	if data.version == 4 and not _game_space(data.get("game_space")): return false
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
	mapping_revision = int(frame.game_space.revision) if frame.version == 4 else 0
	return true

func _valid_sample(value: Variant, side: String, version: int) -> bool:
	if not value is Dictionary or not _point(value.get("position"),version): return false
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
	return version >= 3 or not value.eligible or value.age_ms <= HIT_TIMEOUT_MS

func uses_game_space() -> bool:
	return frame.get("version") == 4

## Adopt the worker's newest snapshot without recalculating camera geometry.
func apply_validated_snapshot(snapshot: Dictionary) -> void:
	frame = snapshot.frame
	session = str(snapshot.frame.session)
	last_sequence = int(snapshot.frame.sequence)
	last_received = int(snapshot.received)
	transit_ms = int(snapshot.transit_ms)
	mapping_revision = int(frame.game_space.revision) if uses_game_space() else 0

func space_identity() -> String:
	if frame.is_empty(): return ""
	return session+"/game/"+str(int(frame.game_space.epoch)) if uses_game_space() else session+"/image"

func poll(now: int) -> void:
	if not listening: return
	for _i in range(mini(socket.get_available_packet_count(), 128)):
		var packet := socket.get_packet()
		if packet.size() <= 4096:
			ingest(JSON.parse_string(packet.get_string_from_utf8()), now)

func sample(side: String, now: int) -> Variant:
	if frame.is_empty() or now < last_received: return null
	var timeout := DISPLAY_TIMEOUT_MS if frame.version >= 3 else STREAM_TIMEOUT_MS
	if now-last_received+transit_ms > timeout: return null
	var value: Variant = frame.get(side)
	if value == null or value.age_ms + now - last_received + transit_ms > DISPLAY_TIMEOUT_MS: return null
	return value

func point(side: String, now: int) -> Variant:
	var value: Variant = sample(side, now)
	if value == null: return null
	return Vector2(float(value.position[0]) if uses_game_space() else 1.0-float(value.position[0]), float(value.position[1]))

func can_hit(side: String, now: int) -> bool:
	var value: Variant = sample(side, now)
	return value != null and value.get("eligible", false) and value.age_ms + now - last_received + transit_ms <= HIT_TIMEOUT_MS
