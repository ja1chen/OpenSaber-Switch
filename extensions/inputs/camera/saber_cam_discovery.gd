extends RefCounted
## A bounded DNS-SD one-shot resolver. Ephemeral source ports request a legacy
## unicast reply, so the game does not claim the system's mDNS port.
const SERVICE := ["_sabercam", "_tcp", "local"]
const MAX_PACKET := 9000
const MAX_RECORDS := 64
const INTERVAL_MS := 2000
var socket := PacketPeerUDP.new()
var local_address := ""
var destination := "224.0.0.251"
var destination_port := 5353
var allow_loopback := false
var _id := 0
var _next_browse := 0
var _questions := {}
var _instances := {}
var _services := {}
var _addresses := {}
var _last_detail := {}

func _init(address: String, target: String = "224.0.0.251", port: int = 5353, loopback: bool = false) -> void:
	local_address = address; destination = target; destination_port = port; allow_loopback = loopback

static func usable_address(value: String, loopback: bool = false) -> bool:
	if loopback and value == "127.0.0.1": return true
	var parts := value.split(".")
	if parts.size() != 4: return false
	var numbers: Array[int] = []
	for part in parts:
		if not part.is_valid_int() or str(part.to_int()) != part: return false
		var number := part.to_int()
		if number < 0 or number > 255: return false
		numbers.append(number)
	return numbers[0] == 10 or (numbers[0] == 172 and numbers[1] >= 16 and numbers[1] <= 31) or (numbers[0] == 192 and numbers[1] == 168)

static func _u16(data: PackedByteArray, pos: int) -> int:
	return (int(data[pos]) << 8) | int(data[pos+1])
static func _u32(data: PackedByteArray, pos: int) -> int:
	return (int(data[pos]) << 24) | (int(data[pos+1]) << 16) | (int(data[pos+2]) << 8) | int(data[pos+3])
static func _append_u16(data: PackedByteArray, value: int) -> void:
	data.append((value >> 8) & 255); data.append(value & 255)
static func _key(labels: Array) -> String:
	var lower := PackedStringArray()
	for label in labels: lower.append(str(label).to_lower())
	return "\u001f".join(lower)

static func query(labels: Array, kind: int, identifier: int) -> PackedByteArray:
	var result := PackedByteArray()
	_append_u16(result, identifier); _append_u16(result, 0); _append_u16(result, 1)
	_append_u16(result, 0); _append_u16(result, 0); _append_u16(result, 0)
	var length := 0
	for label in labels:
		var bytes := str(label).to_utf8_buffer()
		if bytes.is_empty() or bytes.size() > 63: return PackedByteArray()
		length += bytes.size()+1
		if length > 255: return PackedByteArray()
		result.append(bytes.size()); result.append_array(bytes)
	result.append(0); _append_u16(result, kind); _append_u16(result, 1)
	return result

# Returns labels and the first byte after the encoded name, following bounded
# compression pointers without allowing loops or out-of-bounds reads.
static func _name(data: PackedByteArray, begin: int) -> Dictionary:
	var pos := begin
	var next := -1
	var visited := {}
	var labels: Array = []
	var length := 0
	for _step in 128:
		if pos < 0 or pos >= data.size() or visited.has(pos): return {}
		visited[pos] = true
		var size := int(data[pos])
		if size == 0:
			if next < 0: next = pos+1
			return {"labels":labels, "next":next}
		if (size & 0xc0) == 0xc0:
			if pos+1 >= data.size(): return {}
			if next < 0: next = pos+2
			pos = ((size & 0x3f) << 8) | int(data[pos+1])
			continue
		if (size & 0xc0) != 0 or size > 63 or pos+1+size > data.size(): return {}
		length += size+1
		if length > 255: return {}
		var raw := data.slice(pos+1,pos+1+size)
		var label := raw.get_string_from_utf8()
		if label.to_utf8_buffer() != raw: return {}
		labels.append(label); pos += size+1
	return {}

static func parse(data: PackedByteArray) -> Dictionary:
	if data.size() < 12 or data.size() > MAX_PACKET: return {}
	var flags := _u16(data,2)
	if (flags & 0x8000) == 0 or (flags & 0x780f) != 0 or (flags & 0x0200) != 0: return {}
	var questions := _u16(data,4)
	var count := _u16(data,6)+_u16(data,8)+_u16(data,10)
	if questions != 1 or count > MAX_RECORDS: return {}
	var question := _name(data,12)
	if question.is_empty(): return {}
	var pos: int = question.next
	if pos+4 > data.size() or (_u16(data,pos+2) & 0x7fff) != 1: return {}
	var question_type := _u16(data,pos); pos += 4
	var records: Array = []
	for _record in count:
		var owner := _name(data,pos)
		if owner.is_empty(): return {}
		pos = owner.next
		if pos+10 > data.size(): return {}
		var kind := _u16(data,pos)
		var klass := _u16(data,pos+2) & 0x7fff
		var ttl := _u32(data,pos+4)
		var size := _u16(data,pos+8)
		pos += 10
		var end := pos+size
		if end > data.size(): return {}
		if klass == 1 and (kind == 12 or kind == 33):
			var offset := pos+6 if kind == 33 else pos
			if offset >= end: return {}
			var value := _name(data,offset)
			if value.is_empty() or int(value.next) != end: return {}
			var record := {"type":kind, "owner":owner.labels, "target":value.labels, "ttl":ttl}
			if kind == 33: record.port = _u16(data,pos+4)
			records.append(record)
		elif klass == 1 and kind == 1 and size == 4:
			records.append({"type":kind, "owner":owner.labels, "address":"%d.%d.%d.%d" % [data[pos],data[pos+1],data[pos+2],data[pos+3]], "ttl":ttl})
		pos = end
	return {"id":_u16(data,0), "question":question.labels, "question_type":question_type, "records":records}

func open() -> Error:
	if not usable_address(local_address,allow_loopback): return ERR_INVALID_PARAMETER
	var err := socket.bind(0,local_address)
	if err != OK: return err
	return socket.set_dest_address(destination,destination_port)

func close() -> void:
	socket.close()

func _ask(labels: Array, kind: int, now: int) -> void:
	if _questions.size() >= 32: return
	_id = (_id % 65535)+1
	var data := query(labels,kind,_id)
	if data.is_empty(): return
	if socket.put_packet(data) == OK:
		_questions[_id] = {"key":_key(labels), "type":kind, "until":now+5000}

func poll(now: int) -> Array:
	for identifier in _questions.keys():
		if int(_questions[identifier].until) <= now: _questions.erase(identifier)
	for key in _last_detail.keys():
		if now-int(_last_detail[key]) > 15000: _last_detail.erase(key)
	for cache in [_instances,_services,_addresses]:
		for key in cache.keys():
			if int(cache[key].until) <= now: cache.erase(key)
	if now >= _next_browse:
		_ask(SERVICE,12,now); _next_browse = now+INTERVAL_MS
	for instance in _instances.keys():
		if not _services.has(instance) and now-int(_last_detail.get(instance,-INTERVAL_MS)) >= INTERVAL_MS:
			_ask(_instances[instance].labels,33,now); _last_detail[instance] = now
	for service in _services.values():
		var target: String = _key(service.target)
		if not _addresses.has(target) and now-int(_last_detail.get(target,-INTERVAL_MS)) >= INTERVAL_MS:
			_ask(service.target,1,now); _last_detail[target] = now
	var packets := 0
	while socket.get_available_packet_count() > 0 and packets < 32:
		var data := socket.get_packet(); var source := socket.get_packet_ip(); packets += 1
		if not usable_address(source,allow_loopback): continue
		var response := parse(data)
		if response.is_empty() or not _questions.has(response.id): continue
		var expected: Dictionary = _questions[response.id]
		if expected.key != _key(response.question) or expected.type != response.question_type: continue
		_apply(response.records,now)
	var result: Array = []
	for instance in _instances.keys():
		if not _services.has(instance): continue
		var service: Dictionary = _services[instance]
		var target: String = _key(service.target)
		if _addresses.has(target):
			var host: String = _addresses[target].address
			if usable_address(host,allow_loopback): result.append({"host":host,"port":service.port,"source":local_address})
	return result

func _apply(records: Array, now: int) -> void:
	# PTR establishes an instance before related SRV and A additional records.
	for record in records:
		if record.type != 12 or _key(record.owner) != _key(SERVICE): continue
		if record.target.size() != SERVICE.size()+1 or _key(record.target.slice(1)) != _key(SERVICE): continue
		var key := _key(record.target)
		if record.ttl == 0: _instances.erase(key)
		elif _instances.has(key) or _instances.size() < 16:
			_instances[key] = {"labels":record.target,"until":now+mini(record.ttl,10)*1000}
	for record in records:
		if record.type != 33: continue
		var key := _key(record.owner)
		if not _instances.has(key): continue
		if record.ttl == 0: _services.erase(key)
		elif int(record.port) > 0 and int(record.port) <= 65535 and (_services.has(key) or _services.size() < 16):
			_services[key] = {"target":record.target,"port":record.port,"until":now+mini(record.ttl,10)*1000}
	for record in records:
		if record.type != 1 or not usable_address(record.address,allow_loopback): continue
		var key := _key(record.owner)
		var wanted := false
		for service in _services.values():
			if _key(service.target) == key: wanted = true; break
		if not wanted: continue
		if record.ttl == 0: _addresses.erase(key)
		elif _addresses.has(key) or _addresses.size() < 16:
			_addresses[key] = {"address":record.address,"until":now+mini(record.ttl,10)*1000}
