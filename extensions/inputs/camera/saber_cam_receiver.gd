extends RefCounted
## Explicit, single-phone LAN session. Discovery, I/O and parsing stay on the
## worker; the game consumes only one replaceable, validated position snapshot.
const CameraInput = preload("res://switch_adapter/camera_input.gd")
const Discovery = preload("res://switch_adapter/saber_cam_discovery.gd")
const MAX_BUFFER := 8192
const MAX_PAYLOAD := 6000
var _mutex := Mutex.new()
var _thread: Thread
var _running := false
var _state := "stopped"
var _error := ""
var _latest := {}

# The test-only loopback override cannot be used by the exported game.
func start(test_options: Dictionary = {}) -> Dictionary:
	if not test_options.is_empty():
		if not OS.has_feature("editor") or test_options.get("local") != "127.0.0.1" or test_options.get("mdns") != "127.0.0.1":
			return {"ok":false,"error":"Invalid discovery configuration."}
		if int(test_options.get("port",0)) < 1 or int(test_options.port) > 65535:
			return {"ok":false,"error":"Invalid discovery port."}
	stop()
	_mutex.lock(); _running = true; _state = "starting"; _error = ""; _latest = {}; _mutex.unlock()
	_thread = Thread.new()
	var result := _thread.start(_run.bind(test_options.duplicate(true)))
	if result != OK:
		_mutex.lock(); _running = false; _state = "error"; _error = "Could not start discovery."; _mutex.unlock()
		_thread = null
		return {"ok":false,"error":"Could not start discovery."}
	return {"ok":true}

func stop() -> void:
	_mutex.lock(); _running = false; _mutex.unlock()
	if _thread != null and _thread.is_started(): _thread.wait_to_finish()
	_thread = null
	_mutex.lock(); _state = "stopped"; _error = ""; _latest = {}; _mutex.unlock()

func status() -> Dictionary:
	_mutex.lock(); var result := {"state":_state,"error":_error}; _mutex.unlock()
	return result

func take_latest() -> Dictionary:
	_mutex.lock(); var result: Dictionary = _latest; _latest = {}; _mutex.unlock()
	return result

func _is_running() -> bool:
	_mutex.lock(); var value := _running; _mutex.unlock(); return value

func _set_state(value: String, message: String = "") -> void:
	_mutex.lock(); _state = value; _error = message; _mutex.unlock()

func _addresses(test_options: Dictionary) -> Array[String]:
	var addresses: Array[String] = []
	if not test_options.is_empty(): return ["127.0.0.1"]
	for interface in IP.get_local_interfaces():
		for item in interface.get("addresses",[]):
			var address := str(item)
			if Discovery.usable_address(address) and address not in addresses: addresses.append(address)
	return addresses

func _run(test_options: Dictionary) -> void:
	var test_mode := not test_options.is_empty()
	var probes := {}
	var next_interfaces := 0
	var attempts := {}
	var peer: StreamPeerTCP = null
	var connecting_since := 0
	var last_received := 0
	var input = CameraInput.new()
	var buffer := PackedByteArray()
	var output := PackedByteArray()
	var session := ""
	var clock_ready := false
	var offset := 0.0
	var nonce := 0
	var pending_nonce := ""
	var ping_sent := 0.0
	var next_ping := 0
	_set_state("waiting")
	while _is_running():
		var now := Time.get_ticks_msec()
		if now >= next_interfaces and peer == null:
			var available := _addresses(test_options)
			for address in probes.keys():
				if address not in available: probes[address].close(); probes.erase(address)
			for address in available:
				if probes.has(address): continue
				var probe = Discovery.new(address,"127.0.0.1" if test_mode else "224.0.0.251",int(test_options.get("port",5353)),test_mode)
				if probe.open() == OK: probes[address] = probe
			_set_state("waiting","No private Wi-Fi address." if probes.is_empty() else "")
			next_interfaces = now+5000
		for key in attempts.keys():
			if int(attempts[key])+10000 < now: attempts.erase(key)
		if peer == null:
			var candidates: Array = []
			for probe in probes.values(): candidates.append_array(probe.poll(now))
			for candidate in candidates:
				var key := "%s:%d" % [candidate.host,candidate.port]
				if now-int(attempts.get(key,-2000)) < 2000: continue
				attempts[key] = now
				var next_peer := StreamPeerTCP.new()
				if next_peer.bind(0,str(candidate.source)) != OK: continue
				if next_peer.connect_to_host(str(candidate.host),int(candidate.port)) != OK: continue
				peer = next_peer; peer.set_no_delay(true)
				connecting_since = now; last_received = now; input = CameraInput.new()
				buffer = PackedByteArray(); output = PackedByteArray(); session = ""; clock_ready = false
				pending_nonce = ""; next_ping = 0
				_set_state("pairing")
				break
		if peer != null:
			peer.poll()
			var status := peer.get_status()
			var disconnect := status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE
			if status == StreamPeerTCP.STATUS_CONNECTING and now-connecting_since > 5000: disconnect = true
			if status == StreamPeerTCP.STATUS_CONNECTED and now-last_received > 15000: disconnect = true
			if status == StreamPeerTCP.STATUS_CONNECTED and session.is_empty() and now-connecting_since > 5000: disconnect = true
			if status == StreamPeerTCP.STATUS_CONNECTED and not disconnect:
				if not session.is_empty() and pending_nonce.is_empty() and now >= next_ping:
					nonce += 1; pending_nonce = str(nonce); ping_sent = Time.get_ticks_usec()/1000000.0
					output.append_array((JSON.stringify({"type":"ping","nonce":pending_nonce})+"\n").to_utf8_buffer())
					next_ping = now+5000
				if not pending_nonce.is_empty() and Time.get_ticks_usec()/1000000.0-ping_sent > 2.0: disconnect = true
				if output.size() > MAX_BUFFER: disconnect = true
				if not disconnect and not output.is_empty():
					var written := peer.put_partial_data(output)
					if written[0] != OK: disconnect = true
					elif int(written[1]) > 0: output = output.slice(int(written[1]))
				if not disconnect:
					var available := peer.get_available_bytes()
					if available > 0:
						var data := peer.get_partial_data(mini(available,4096))
						if data[0] != OK: disconnect = true
						else: buffer.append_array(data[1]); last_received = now
					if buffer.size() > MAX_BUFFER: disconnect = true
					var count := 0
					while not disconnect and count < 32:
						var newline := buffer.find(10)
						if newline < 0: break
						var line := buffer.slice(0,newline).get_string_from_utf8()
						buffer = buffer.slice(newline+1); count += 1
						var message: Variant = JSON.parse_string(line)
						if not message is Dictionary: disconnect = true; break
						if session.is_empty():
							var sid: Variant = message.get("session")
							if message.get("type") != "hello" or message.get("protocol") != "sabercam/1" or not sid is String or sid.is_empty() or sid.length() > 64:
								disconnect = true; break
							session = sid; next_ping = 0
						elif message.get("type") == "pong":
							var raw_time: Variant = message.get("phone_time")
							var received := Time.get_ticks_usec()/1000000.0
							if pending_nonce.is_empty() or message.get("nonce") != pending_nonce or not raw_time is String or raw_time.length() > 24 or not raw_time.is_valid_float() or not is_finite(raw_time.to_float()) or raw_time.to_float() < 0 or received-ping_sent > 2.0:
								disconnect = true; break
							offset = (ping_sent+received)/2.0-raw_time.to_float()
							pending_nonce = ""; clock_ready = true; _set_state("connected")
						elif message.get("type") == "frame":
							var payload: Variant = message.get("payload")
							if not payload is String or payload.length() > MAX_PAYLOAD: disconnect = true; break
							if not clock_ready: continue
							var decoded := Marshalls.base64_to_raw(payload)
							if decoded.size() > 4096: disconnect = true; break
							var frame: Variant = JSON.parse_string(decoded.get_string_from_utf8())
							# The Switch Unix-time implementation returns zero; compare the
							# phone's monotonic sent time with the mapped monotonic clock.
							if frame is Dictionary and (frame.get("version") == 3 or frame.get("version") == 4) and frame.get("session") == session and input.ingest(frame,now,Time.get_ticks_usec()/1000000.0-offset):
								var snapshot := {"frame":input.frame.duplicate(true),"received":input.last_received,"transit_ms":input.transit_ms}
								_mutex.lock(); _latest = snapshot; _mutex.unlock()
						else: disconnect = true
			if disconnect:
				peer.disconnect_from_host(); peer = null; buffer = PackedByteArray(); output = PackedByteArray()
				_mutex.lock(); _latest = {}; _mutex.unlock()
				_set_state("waiting")
		OS.delay_msec(4)
	if peer != null: peer.disconnect_from_host()
	for probe in probes.values(): probe.close()
