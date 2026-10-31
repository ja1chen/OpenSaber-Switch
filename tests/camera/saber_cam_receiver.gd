extends SceneTree
const Discovery = preload("res://switch_adapter/saber_cam_discovery.gd")
const Receiver = preload("res://switch_adapter/saber_cam_receiver.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func u16(data: PackedByteArray, value: int) -> void:
	data.append((value >> 8) & 255); data.append(value & 255)
func u32(data: PackedByteArray, value: int) -> void:
	data.append((value >> 24) & 255); data.append((value >> 16) & 255); data.append((value >> 8) & 255); data.append(value & 255)
func pointer(data: PackedByteArray, offset: int) -> void:
	data.append(0xc0 | (offset >> 8)); data.append(offset & 255)
func label(data: PackedByteArray, value: String) -> void:
	var bytes := value.to_utf8_buffer(); data.append(bytes.size()); data.append_array(bytes)
func header(data: PackedByteArray, kind: int, size: int) -> void:
	u16(data,kind); u16(data,1); u32(data,10); u16(data,size)
func sample_response() -> PackedByteArray:
	var query: PackedByteArray = Discovery.query(Discovery.SERVICE,12,0x1234)
	var data := PackedByteArray([0x12,0x34,0x84,0,0,1,0,1,0,0,0,2])
	data.append_array(query.slice(12))
	pointer(data,12); header(data,12,12)
	var instance := data.size(); label(data,"Saber Cam"); pointer(data,12)
	pointer(data,instance)
	var target := PackedByteArray(); label(target,"phone"); label(target,"local"); target.append(0)
	header(data,33,6+target.size()); u16(data,0); u16(data,0); u16(data,45810)
	var host := data.size(); data.append_array(target)
	pointer(data,host); header(data,1,4); data.append_array(PackedByteArray([192,168,1,23]))
	return data
func _initialize() -> void:
	var request: PackedByteArray = Discovery.query(Discovery.SERVICE,12,0x1234)
	check(request.size() > 20 and request[0] == 0x12 and request[1] == 0x34 and request[5] == 1,"PTR query carries identifier and one question")
	check(Discovery.query(["a".repeat(64)],12,1).is_empty(),"overlong label is rejected")
	check(Discovery.usable_address("192.168.4.2") and Discovery.usable_address("10.0.0.3") and Discovery.usable_address("172.20.4.1"),"private IPv4 addresses are accepted")
	check(not Discovery.usable_address("127.0.0.1") and not Discovery.usable_address("192.168.001.1") and not Discovery.usable_address("0.0.0.0"),"loopback, ambiguous and wildcard addresses are rejected in production")
	var data := sample_response()
	var response: Dictionary = Discovery.parse(data)
	check(not response.is_empty() and response.id == 0x1234 and response.question_type == 12,"legacy DNS reply and question are parsed")
	check(response.get("records",[]).size() == 3,"compressed PTR, SRV and A records are decoded")
	if not response.is_empty() and response.records.size() == 3:
		check(response.records[0].target == ["Saber Cam","_sabercam","_tcp","local"],"PTR selects a Saber Cam instance")
		check(response.records[1].port == 45810 and response.records[1].target == ["phone","local"],"SRV resolves service port and host")
		check(response.records[2].address == "192.168.1.23","A record resolves the iPhone address")
		var resolver = Discovery.new("192.168.1.5")
		resolver._apply(response.records,1000)
		check(resolver._instances.size() == 1 and resolver._services.size() == 1 and resolver._addresses.size() == 1,"records associate with the discovered service")
		var separate = Discovery.new("192.168.1.5")
		separate._apply([response.records[0]],1000)
		separate._apply([response.records[1]],1001)
		separate._apply([response.records[2]],1002)
		check(separate._instances.size() == 1 and separate._services.size() == 1 and separate._addresses.size() == 1,"PTR, SRV and address can arrive in separate responses")
		var unrelated := [{"type":33,"owner":["other"],"target":["other","local"],"ttl":10,"port":1234}]
		resolver._apply(unrelated,1000)
		check(resolver._services.size() == 1,"unrelated records cannot become candidates")
	var truncated := data.slice(0,data.size()-1)
	check(Discovery.parse(truncated).is_empty(),"truncated response is rejected")
	var error := data.duplicate(); error[3] = 3
	check(Discovery.parse(error).is_empty(),"DNS error response is rejected")
	var loop := PackedByteArray([0,1,0x84,0,0,1,0,0,0,0,0,0,0xc0,0x0c,0,12,0,1])
	check(Discovery.parse(loop).is_empty(),"compression pointer loops are rejected")
	var huge := PackedByteArray(); huge.resize(9001)
	check(Discovery.parse(huge).is_empty(),"oversized packet is rejected")
	var receiver = Receiver.new()
	check(receiver.status().state == "stopped","discovery is disabled by default")
	check(not receiver.start({"local":"0.0.0.0","mdns":"127.0.0.1","port":5353}).ok,"test override cannot choose a wildcard address")
	print("SABER_CAM_RECEIVER_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
