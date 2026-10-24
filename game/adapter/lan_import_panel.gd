extends Panel
## A deliberate local-only upload session replaces the original always-on
## uploader. Entering this page only enumerates local addresses; it never binds.
signal closed()
signal installed(result: Dictionary)
const Transport = preload("res://switch_adapter/lan_import_transport.gd")
var address_provider: Callable
var transport_factory: Callable
var transport: Node
var address_picker := OptionButton.new()
var start_button := Button.new()
var close_button := Button.new()
var status_label := Label.new()
var url_label := Label.new()
var _addresses: Array[String] = []
var _last_message := ""
var _cleanup_locked := false

func _ready() -> void:
	position = Vector2(110,72)
	size = Vector2(1060,535)
	var style := StyleBoxFlat.new()
	style.bg_color = Color.BLACK
	style.border_color = Color.WHITE
	style.set_border_width_all(4)
	add_theme_stylebox_override("panel",style)
	_add_label("Local song upload",Vector2(24,18),Vector2(1010,40),28)
	_add_label("Choose this Switch's private Wi-Fi address, then press Start.\nOpen the temporary URL on your phone or computer on the same trusted Wi-Fi.\nHTTP is not encrypted. One ZIP, up to 64 MiB; the session expires after 2 minutes.\nUse songs you are allowed to use. Starting is optional; B always cancels.",Vector2(24,70),Vector2(1010,125),21)
	address_picker.position = Vector2(24,208)
	address_picker.size = Vector2(430,46)
	address_picker.add_theme_font_size_override("font_size",22)
	add_child(address_picker)
	start_button.text = "Start 2-minute upload"
	start_button.position = Vector2(475,208)
	start_button.size = Vector2(555,46)
	start_button.add_theme_font_size_override("font_size",22)
	start_button.pressed.connect(start_explicit)
	add_child(start_button)
	status_label.position = Vector2(24,274)
	status_label.size = Vector2(1010,114)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_font_size_override("font_size",21)
	add_child(status_label)
	url_label.position = Vector2(24,394)
	url_label.size = Vector2(1010,54)
	url_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	url_label.add_theme_font_size_override("font_size",22)
	add_child(url_label)
	close_button.text = "Cancel / Back (B)"
	close_button.position = Vector2(700,456)
	close_button.size = Vector2(330,52)
	close_button.add_theme_font_size_override("font_size",22)
	close_button.pressed.connect(cancel_and_close)
	add_child(close_button)
	hide()

func _add_label(text: String, at: Vector2, bounds: Vector2, font_size: int) -> void:
	var label := Label.new()
	label.text = text
	label.position = at
	label.size = bounds
	label.add_theme_font_size_override("font_size",font_size)
	add_child(label)

static func private_ipv4(address: String) -> bool:
	var octets := address.split(".")
	if octets.size() != 4: return false
	var numbers: Array[int] = []
	for part in octets:
		if not part.is_valid_int() or str(part.to_int()) != part: return false
		var value := part.to_int()
		if value < 0 or value > 255: return false
		numbers.append(value)
	return numbers[0] == 10 or (numbers[0] == 172 and numbers[1] >= 16 and numbers[1] <= 31) or (numbers[0] == 192 and numbers[1] == 168)

func show_import() -> void:
	if visible: return
	_addresses.clear()
	address_picker.clear()
	# This is local interface enumeration, not remote peer discovery or probing.
	var local_addresses = address_provider.call() if address_provider.is_valid() else IP.get_local_addresses()
	for raw in local_addresses:
		var address := str(raw)
		if private_ipv4(address) and address not in _addresses: _addresses.append(address)
	_addresses.sort()
	for address in _addresses: address_picker.add_item(address)
	address_picker.disabled = _addresses.is_empty()
	start_button.disabled = _addresses.is_empty() or _cleanup_locked
	_last_message = "Not listening. Press Start only when ready." if not _addresses.is_empty() else "No private IPv4 address available. Connect the Switch to your trusted Wi-Fi, then reopen this page."
	if _cleanup_locked: _last_message = "Temporary-storage cleanup needs attention. Further uploads are blocked for this session."
	status_label.text = _last_message
	url_label.text = ""
	show()
	if transport != null: _status_changed(transport.status())
	if not _addresses.is_empty(): address_picker.grab_focus()
	else: close_button.grab_focus()

func start_explicit() -> void:
	if not visible or start_button.disabled: return
	var index := address_picker.selected
	if index < 0 or index >= _addresses.size(): return
	if transport == null:
		transport = transport_factory.call() if transport_factory.is_valid() else Transport.new()
		add_child(transport)
		transport.session_started.connect(_session_started)
		transport.status_changed.connect(_status_changed)
		transport.finished.connect(_finished)
		transport.song_installed.connect(_installed)
	var result: Dictionary = transport.start_explicit(_addresses[index],45800)
	if not result.ok:
		_last_message = str(result.get("error","The upload session could not start."))
		status_label.text = _last_message
		url_label.text = ""
	else:
		_status_changed(transport.status())
		close_button.grab_focus()

func _session_started(result: Dictionary) -> void:
	url_label.text = result.url # Only in the live local UI; never logged or saved.
	_last_message = "Waiting for one song ZIP. Keep this page open."
	_status_changed(transport.status())

func _status_changed(state: Dictionary) -> void:
	var active: bool = state.get("phase","disabled") != "disabled" or state.get("completion_pending",false)
	start_button.disabled = active or _addresses.is_empty() or _cleanup_locked
	address_picker.disabled = active or _addresses.is_empty()
	if not active: url_label.text = ""

func _process(_delta: float) -> void:
	if not visible or transport == null: return
	var state: Dictionary = transport.status()
	var phase: String = state.get("phase","disabled")
	if phase == "disabled": status_label.text = _last_message
	else:
		var remaining := maxi(0,ceili(float(int(state.get("expires_ms",0))-Time.get_ticks_msec())/1000.0))
		status_label.text = "%s. %d seconds remain. B cancels and closes the session." % [phase.capitalize(),remaining]

func _installed(result: Dictionary) -> void:
	installed.emit(result) # Reload local list only after the atomic commit.

func _finished(result: Dictionary) -> void:
	url_label.text = ""
	_last_message = "Song installed. Return to the song list to play." if result.get("ok",false) and result.get("code","") == "installed" else str(result.get("error","Upload session ended. Start explicitly to try again."))
	if result.has("cleanup_warning"):
		_cleanup_locked = true
		_last_message += "\n" + str(result.cleanup_warning)
	status_label.text = _last_message
	_status_changed(transport.status())

func cancel_and_close() -> void:
	if transport != null: transport.cancel()
	url_label.text = ""
	hide()
	closed.emit()

func shutdown() -> void:
	if transport != null: transport.shutdown()
	url_label.text = ""

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		if transport != null: transport.pause_import()
		url_label.text = ""

func _exit_tree() -> void:
	shutdown()
