extends Node
## TV-only main-menu layout and bounded page navigation. Existing song loading,
## filtering, sorting and difficulty selection remain owned by MainMenu.
var bridge
var menu
var toolbar := Control.new()
var page_label := Label.new()
var tabs: Array[Button] = []
var tab_key_left := Label.new()
var tab_key_right := Label.new()
var sort_shortcut := Label.new()
var action_hint := Label.new()
var stick_hint := Label.new()
var page_hint := Label.new()
var cancel_hint := Label.new()
var footer := Control.new()
var version_label := Label.new()
var settings_note := Label.new()
var saber_cam_toggle := Button.new()
var saber_cam_label := Label.new()
var saber_cam_status := Panel.new()
var saber_cam_status_style := StyleBoxFlat.new()
const SABER_CAM_OFF := Color("8292a5")
const SABER_CAM_DISCONNECTED := Color("ff646b")
const SABER_CAM_CONNECTED := Color("55d98b")
const FooterIcon = preload("res://switch_adapter/left_stick_icon.gd")
var stick_icon = FooterIcon.new()
var vertical_icon = FooterIcon.new()
var horizontal_icon = FooterIcon.new()
var accept_icon = FooterIcon.new()
var cancel_icon = FooterIcon.new()
var _footer_hint_key := ""
var _tab_style_index := -1
var _shortcuts_down := {JOY_BUTTON_Y: false, JOY_BUTTON_X: false}
var _cam_shortcut_down := false
var _sort_shortcut_down := false
var _axis_latched := {JOY_AXIS_LEFT_X: false, JOY_AXIS_LEFT_Y: false}
var _shoulder_down := {JOY_BUTTON_LEFT_SHOULDER: false, JOY_BUTTON_RIGHT_SHOULDER: false}
var _was_available := false
var _last_page_state := ""
var _online_pending_index := -1
var _online_pending_count := 0
var _online_pending_selection := -1
var _online_pending_request: RefCounted
var _settings_repeat_direction := 0
var _settings_repeat_wait := 0.0

func configure(owner_bridge: Node) -> void:
	bridge = owner_bridge
	menu = bridge.game.menu
	# Keep the original font scale while replacing the old VR panel geometry.
	menu.position = Vector2(292,104)
	menu.size = Vector2(946,548)/menu.scale
	_place(bridge.game.highscore_canvas.ui_control,Rect2(18,104,260,548))
	toolbar.name = "HomeToolbar"
	toolbar.position = Vector2(18,16)
	toolbar.size = Vector2(1220,56)
	toolbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bridge.layer.add_child(toolbar)
	bridge.layer.move_child(toolbar,0)
	for i in 3:
		var tab := Button.new()
		tab.name = ["SongsTab", "OnlineTab", "SettingsTab"][i]
		tab.text = ["Songs", "Online songs", "Settings"][i]
		tab.position = Vector2(312 + i * 184, 0)
		tab.size = Vector2(184, 48)
		tab.focus_mode = Control.FOCUS_NONE
		tab.set_meta("switch_tv_styled", true)
		tab.pressed.connect(select_tab.bind(i))
		toolbar.add_child(tab)
		tabs.append(tab)
	for item in [[tab_key_left, "L", Vector2(254, 5)], [tab_key_right, "R", Vector2(874, 5)]]:
		var key: Label = item[0]
		key.text = item[1]
		key.position = item[2]
		key.size = Vector2(40, 38)
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		key.add_theme_font_size_override("font_size", 20)
		var key_box := StyleBoxFlat.new()
		key_box.bg_color = Color("263746")
		key_box.border_color = Color("8292a5")
		key_box.set_border_width_all(1)
		key_box.set_corner_radius_all(8)
		key.add_theme_stylebox_override("normal", key_box)
		toolbar.add_child(key)
	saber_cam_toggle.name = "SaberCamToggle"
	saber_cam_toggle.position = Vector2(1070, 0)
	saber_cam_toggle.size = Vector2(150, 48)
	saber_cam_toggle.focus_mode = Control.FOCUS_NONE
	saber_cam_toggle.accessibility_name = "Saber Cam"
	saber_cam_toggle.set_meta("switch_tv_styled", true)
	for style in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		saber_cam_toggle.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	saber_cam_toggle.pressed.connect(_toggle_saber_cam)
	toolbar.add_child(saber_cam_toggle)
	# Keep content independent of the button's hover/pressed styles so the
	# label and status indicator remain at the same position in every state.
	var cam_layout := HBoxContainer.new()
	cam_layout.alignment = BoxContainer.ALIGNMENT_END
	cam_layout.add_theme_constant_override("separation", 8)
	cam_layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	saber_cam_toggle.add_child(cam_layout)
	cam_layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var cam_shortcut := Label.new()
	cam_shortcut.text = "+"
	cam_shortcut.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cam_shortcut.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cam_shortcut.add_theme_font_size_override("font_size", 17)
	cam_shortcut.add_theme_color_override("font_color", Color("aebdcb"))
	cam_shortcut.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cam_layout.add_child(cam_shortcut)
	saber_cam_label.text = "Saber Cam"
	saber_cam_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	saber_cam_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	saber_cam_label.add_theme_font_size_override("font_size", 17)
	saber_cam_label.add_theme_color_override("font_color", Color("eef4fa"))
	saber_cam_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cam_layout.add_child(saber_cam_label)
	var dot_holder := MarginContainer.new()
	dot_holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot_holder.add_theme_constant_override("margin_top", 4)
	dot_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cam_layout.add_child(dot_holder)
	saber_cam_status.custom_minimum_size = Vector2(10, 10)
	saber_cam_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	saber_cam_status.set_meta("switch_tv_styled", true)
	saber_cam_status_style.set_corner_radius_all(5)
	saber_cam_status.add_theme_stylebox_override("panel", saber_cam_status_style)
	dot_holder.add_child(saber_cam_status)
	_refresh_tab_style()
	# Preserve node paths and existing signal connections on original buttons.
	menu.get_node("Settings_Button").hide()
	bridge.upload_button.hide()
	bridge.catalog_button.hide()
	menu.get_node("Exit_Button").hide()
	_home(menu.get_node("Search_Button"),Rect2(16,16,100,32))
	var search_query: Label = menu.get_node("Search_Button/Label")
	search_query.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	search_query.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	search_query.clip_text = true
	search_query.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	search_query.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(search_query,Rect2(316,120,84,32))
	sort_shortcut.name = "SortShortcut"
	sort_shortcut.text = "-"
	sort_shortcut.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sort_shortcut.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sort_shortcut.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sort_shortcut.add_theme_font_size_override("font_size",roundi(18.0/menu.scale.x))
	sort_shortcut.add_theme_color_override("font_color",Color("aebdcb"))
	sort_shortcut.add_theme_stylebox_override("normal",StyleBoxEmpty.new())
	menu.add_child(sort_shortcut)
	_home(sort_shortcut,Rect2(330,17,18,30))
	_home(menu.playlist_selector,Rect2(348,16,188,32))
	_home(menu.songs_menu,Rect2(16,60,520,384))
	menu.songs_menu.max_columns = 1
	_home(menu.get_node("Songs_Label2"),Rect2(548,16,144,32))
	_home(menu.diff_menu,Rect2(548,60,144,384))
	_home(menu.get_node("cover"),Rect2(708,60,222,190))
	var details: Label = menu.get_node("SongInfo_Label")
	details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.clip_text = true
	details.max_lines_visible = 8
	_home(details,Rect2(708,264,222,176))
	menu.get_node("LoadPlaylists_Button").text = "Refresh"
	menu.delete_button.text = "Delete"
	menu.get_node("Play_Button").show()
	_home(menu.get_node("LoadPlaylists_Button"),Rect2(16,488,160,44))
	_home(menu.delete_button,Rect2(188,488,164,44))
	_home(menu.get_node("Play_Button"),Rect2(364,488,172,44))
	menu.get_node("upload_url").hide()
	# Keep the original version node for its existing script path; the shared
	# footer mirrors it on each of the three tabs.
	menu.get_node("version").hide()
	page_label.name = "SongPageStatus"
	page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	page_label.add_theme_font_size_override("font_size",roundi(14.0/menu.scale.x))
	page_label.add_theme_color_override("font_color",Color("8292a5"))
	page_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_child(page_label)
	_home(page_label,Rect2(16,448,520,30))
	footer.name = "HomeFooter"
	footer.position = Vector2(0, 660)
	footer.size = Vector2(1280, 60)
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bridge.layer.add_child(footer)
	version_label.name = "FooterVersion"
	version_label.position = Vector2(18, 13)
	version_label.size = Vector2(250, 28)
	version_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	version_label.add_theme_font_size_override("font_size", 15)
	version_label.add_theme_color_override("font_color", Color("8292a5"))
	version_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(version_label)
	settings_note.position = Vector2(195, 13)
	settings_note.size = Vector2(215, 28)
	settings_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	settings_note.add_theme_font_size_override("font_size", 14)
	settings_note.add_theme_color_override("font_color", Color("8292a5"))
	settings_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(settings_note)
	stick_icon.name = "LeftStickIcon"
	stick_icon.position = Vector2(900, 13)
	stick_icon.size = Vector2(26, 26)
	stick_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(stick_icon)
	for item in [[vertical_icon,"vertical",Vector2(12,18)], [horizontal_icon,"horizontal",Vector2(14,18)], [accept_icon,"A",Vector2(18,18)], [cancel_icon,"B",Vector2(18,18)]]:
		var icon: Control = item[0]
		icon.set("kind", item[1])
		icon.size = item[2]
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		footer.add_child(icon)
	for item in [[stick_hint,"LeftStickHint"], [page_hint,"LeftStickPageHint"], [action_hint,"HomeConfirmHint"], [cancel_hint,"HomeCancelHint"]]:
		var label: Label = item[0]
		label.name = item[1]
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.add_theme_font_size_override("font_size", 14)
		label.add_theme_color_override("font_color", Color("aebdcb") if label in [stick_hint,page_hint] else Color("eef4fa"))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		footer.add_child(label)
	# Outlines retain legibility over the stage without an opaque strip.
	for label in [version_label, settings_note, stick_hint, page_hint, action_hint, cancel_hint]:
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 3)
	bridge.catalog_panel.httpreq.request_completed.connect(_online_request_completed)
	bridge.catalog_panel.item_list.focus_exited.connect(_cancel_pending_online_selection)
	_refresh()

func _place(control: Control, screen: Rect2) -> void:
	var parent := control.get_parent()
	var transform := Transform2D.IDENTITY
	if parent is CanvasItem: transform = parent.get_global_transform()
	control.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	control.position = transform.affine_inverse()*screen.position
	control.size = screen.size/transform.get_scale().abs()

func _home(control: Control, bounds: Rect2) -> void:
	_place(control,Rect2(Vector2(292,104)+bounds.position,bounds.size))

func _place_hint_label(label: Label, x: float) -> float:
	var font := label.get_theme_font("font")
	var font_size := label.get_theme_font_size("font_size")
	var width := ceilf(font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x) + 4.0
	label.position = Vector2(x, 12)
	label.size = Vector2(width, 28)
	return x + width

func _set_footer_hints(vertical: String, horizontal: String, confirm: String, cancel: String) -> void:
	var key := "|".join([vertical,horizontal,confirm,cancel])
	if key == _footer_hint_key: return
	_footer_hint_key = key
	stick_hint.text = vertical
	page_hint.text = horizontal
	action_hint.text = confirm
	cancel_hint.text = cancel
	var x := 931.0
	vertical_icon.position = Vector2(x, 17); x += 14.0
	x = _place_hint_label(stick_hint, x) + 5.0
	horizontal_icon.position = Vector2(x, 17); x += 16.0
	x = _place_hint_label(page_hint, x) + 7.0
	accept_icon.position = Vector2(x, 17); x += 20.0
	x = _place_hint_label(action_hint, x) + 5.0
	cancel_icon.position = Vector2(x, 17); x += 20.0
	_place_hint_label(cancel_hint, x)

func controls() -> Array[Control]:
	return [menu.get_node("Search_Button"),menu.playlist_selector,menu.songs_menu,menu.diff_menu,
		menu.get_node("LoadPlaylists_Button"),menu.delete_button,menu.get_node("Play_Button")]

func _home_visible() -> bool:
	return bridge.initialized and bridge.game._startup_loading.finished and bridge.game.gamestate==bridge.game.gamestate_mapselection and not bridge.game.map_source_dialogs.visible and not bridge.lan_panel.visible

func available() -> bool:
	return _home_visible() and not bridge.game._map_start_in_progress and not bridge.game.highscore_keyboard.visible and not menu.playlist_selector.get_popup().visible

func _refresh_saber_cam() -> void:
	saber_cam_toggle.visible = _home_visible() and bridge.saber_cam_receiver != null
	if not saber_cam_toggle.visible: return
	var state: Dictionary = bridge.saber_cam_receiver.status()
	var color := SABER_CAM_DISCONNECTED
	var description := "Not connected"
	if state.state == "stopped":
		color = SABER_CAM_OFF
		description = "Off"
	elif state.state == "connected":
		color = SABER_CAM_CONNECTED
		description = "Connected"
	if saber_cam_status_style.bg_color != color: saber_cam_status_style.bg_color = color
	if saber_cam_toggle.accessibility_description != description: saber_cam_toggle.accessibility_description = description

func _toggle_saber_cam() -> void:
	if available() and menu.delete_button.text != "Sure?": bridge.toggle_saber_cam()
	_refresh_saber_cam()

func _process(delta: float) -> void:
	if menu == null: return
	if _settings_repeat_direction != 0:
		if not _settings_available():
			_settings_repeat_direction = 0
		else:
			_settings_repeat_wait -= minf(maxf(delta, 0.0), 0.1)
			if _settings_repeat_wait <= 0.0:
				_settings_step(_settings_repeat_direction)
				_settings_repeat_wait = 0.16
	toolbar.visible = _tabs_visible()
	footer.visible = toolbar.visible
	_refresh_saber_cam()
	if toolbar.visible:
		var current := current_tab()
		version_label.text = "OpenSaber Motion"
		settings_note.text = "Apply saves | L/R cancels" if current == 2 else ""
		var focused := get_viewport().gui_get_focus_owner()
		if current == 0 and not bridge.game.highscore_keyboard.visible and not menu.playlist_selector.get_popup().visible:
			if focused == menu.songs_menu: _set_footer_hints("Songs", "Pages", "OK", "Cancel")
			elif focused == menu.diff_menu: _set_footer_hints("Diff", "Actions", "OK", "Cancel")
			else: _set_footer_hints("Select", "Actions", "OK", "Cancel")
		elif current == 1 and _catalog_available() and focused == bridge.catalog_panel.item_list:
			_set_footer_hints("Songs", "Pages", "Actions", "Back")
		elif current == 2: _set_footer_hints("Select", "Adjust", "OK", "Cancel")
		else: _set_footer_hints("", "Navigate", "OK", "Cancel")
		if current != _tab_style_index: _refresh_tab_style()
	var active := available()
	if active and not _was_available:
		for axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]: _axis_latched[axis] = absf(Input.get_joy_axis(0, axis)) > 0.25
	_was_available = active
	if not toolbar.visible: return
	var query: String = menu.get_node("Search_Button/Label").text
	menu.get_node("Search_Button").text = "Search" if query.is_empty() else ""
	menu.get_node("Search_Button").tooltip_text = "Search songs" if query.is_empty() else "Filter: "+query
	_refresh()

func page_size() -> int:
	return _list_page_size(menu.songs_menu)

func _list_page_size(list: ItemList) -> int:
	var pitch := float(list.fixed_icon_size.y+list.get_theme_constant("v_separation"))
	if list.item_count>1:
		var distance := list.get_item_rect(1,false).position.y-list.get_item_rect(0,false).position.y
		if distance>0: pitch = distance
	elif list.item_count==1:
		pitch = maxf(pitch,list.get_item_rect(0,false).size.y)
	var content := list.size.y-list.get_theme_stylebox("panel").get_minimum_size().y
	return maxi(1,floori(content/maxf(1.0,pitch)))

func _selected() -> int:
	var selected: PackedInt32Array = menu.songs_menu.get_selected_items()
	return selected[0] if not selected.is_empty() else 0

func _refresh() -> void:
	var count: int = menu.songs_menu.item_count
	var size := page_size()
	var pages := ceili(float(count)/size)
	var current := mini(pages-1,floori(float(_selected())/size)) if count>0 else 0
	var details: Label = menu.get_node("SongInfo_Label")
	if details.tooltip_text!=details.text: details.tooltip_text = details.text
	var key := "%d:%d:%d" % [count,size,current]
	if key==_last_page_state: return
	_last_page_state = key
	page_label.text = "Page %d/%d | Left/Right" % [current+1,pages] if count>0 else "No songs"

func page(direction: int) -> void:
	if not available() or direction not in [-1,1]: return
	var list: ItemList = menu.songs_menu
	if list.item_count==0: return
	var size := page_size()
	var pages := ceili(float(list.item_count)/size)
	var current := floori(float(_selected())/size)
	var target_page := clampi(current+direction,0,pages-1)
	if target_page==current: return
	var target := target_page*size
	menu._select_song(target)
	list.grab_focus()
	var offset := list.get_theme_stylebox("panel").get_content_margin(SIDE_TOP)
	list.get_v_scroll_bar().value = maxf(0.0,list.get_item_rect(target,false).position.y-offset)
	_refresh()

func _refresh_tab_style() -> void:
	_tab_style_index = current_tab()
	for i in tabs.size():
		var active := i == _tab_style_index
		var box := StyleBoxFlat.new()
		box.bg_color = Color("1c3540") if active else Color("111923")
		box.border_color = Color("58dfd0") if active else Color("354351")
		box.border_width_bottom = 4 if active else 1
		box.border_width_top = 1
		box.border_width_left = 1
		box.border_width_right = 1
		box.corner_radius_top_left = 7
		box.corner_radius_top_right = 7
		for state in ["normal", "hover", "pressed", "hover_pressed"]: tabs[i].add_theme_stylebox_override(state, box)
		for state in ["font_color", "font_hover_color", "font_pressed_color"]: tabs[i].add_theme_color_override(state, Color("58dfd0") if active else Color("aebdcb"))

func current_tab() -> int:
	if bridge.game.gamestate == bridge.game.gamestate_settings: return 2
	if bridge.game.map_source_dialogs.visible: return 1
	return 0

func _tabs_visible() -> bool:
	return bridge.initialized and bridge.game._startup_loading.finished and bridge.game.gamestate in [bridge.game.gamestate_mapselection, bridge.game.gamestate_settings] and not bridge.lan_panel.visible

func _tabs_available() -> bool:
	if not _tabs_visible() or bridge.game._map_start_in_progress: return false
	if bridge.game.highscore_keyboard.visible or bridge.online_keyboard.visible: return false
	if menu.delete_button.text == "Sure?": return false
	for control in bridge.layer.find_children("*", "Control", true, false):
		if (control is OptionButton or control is ColorPickerButton) and control.get_popup().visible: return false
	return true

func select_tab(target: int) -> void:
	if not _tabs_available() or target < 0 or target > 2 or target == current_tab(): return
	if bridge._local_upload_busy() or bridge.catalog_panel._download_active or not bridge.catalog_panel.downloading.is_empty() or bridge.catalog_panel._install_thread != null:
		bridge.show_notice("Finish or cancel the active transfer first")
		return
	if current_tab() == 2:
		# Match B: pending settings are discarded unless Apply was used.
		Settings.reload()
		bridge.game.settings_panel.set_controls_from_settings()
		bridge.game._on_settings_Panel_apply()
	if bridge.game.map_source_dialogs.visible:
		bridge.game.show_MapSourceDialogs(false)
	if target == 1:
		bridge.open_catalog_sources()
	elif target == 2:
		bridge.game._settings_button()
	else:
		menu.songs_menu.grab_focus()

func _catalog_available() -> bool:
	return _tabs_visible() and bridge.game.gamestate == bridge.game.gamestate_mapselection and bridge.game.map_source_dialogs.visible and bridge.catalog_canvas.visible and not bridge.online_keyboard.visible

func _settings_available() -> bool:
	if not _tabs_visible() or bridge.game.gamestate != bridge.game.gamestate_settings: return false
	for control in bridge.game.settings_panel.find_children("*", "Control", true, false):
		if (control is OptionButton or control is ColorPickerButton) and control.get_popup().visible: return false
	return true

func _online_select(index: int, align_page: bool = false) -> void:
	if not _catalog_available(): return
	var panel = bridge.catalog_panel
	var list: ItemList = panel.item_list
	if index < 0 or index >= list.item_count: return
	list.select(index)
	if index < panel.song_data.size(): panel._on_ItemList_item_selected(index)
	list.grab_focus()
	list.ensure_current_is_visible()
	if align_page:
		var offset := list.get_theme_stylebox("panel").get_content_margin(SIDE_TOP)
		list.get_v_scroll_bar().value = maxf(0.0, list.get_item_rect(index, false).position.y - offset)

func _online_step(direction: int) -> void:
	_cancel_pending_online_selection()
	var list: ItemList = bridge.catalog_panel.item_list
	if list.item_count == 0: return
	var selected := list.get_selected_items()
	var current := selected[0] if not selected.is_empty() else (-1 if direction > 0 else list.item_count)
	_online_select(clampi(current + direction, 0, list.item_count - 1))

func _online_page(direction: int) -> void:
	_cancel_pending_online_selection()
	var panel = bridge.catalog_panel
	var list: ItemList = panel.item_list
	if list.item_count == 0: return
	var selected := list.get_selected_items()
	var current := selected[0] if not selected.is_empty() else 0
	var size := _list_page_size(list)
	var target := (floori(float(current) / size) + direction) * size
	if target < 0: return
	if target < list.item_count:
		_online_select(target, true)
		return
	if direction < 0 or panel.prev_request == null: return
	if panel._scroll_page_request_pending or panel.next_page_available >= 0:
		_online_pending_index = target
		_online_pending_count = list.item_count
		_online_pending_selection = selected[0] if not selected.is_empty() else -1
		_online_pending_request = panel.prev_request
		if not panel._scroll_page_request_pending:
			panel._scroll_page_request_pending = true
			panel.prev_request.page = panel.next_page_available
			panel.update_list(panel.prev_request)

func _online_request_completed(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if _online_pending_index < 0: return
	var index := _online_pending_index
	var previous_count := _online_pending_count
	var previous_selection := _online_pending_selection
	var request := _online_pending_request
	_cancel_pending_online_selection()
	if result == 0 and code == 200:
		_finish_online_page.call_deferred(index, previous_count, previous_selection, request)

func _cancel_pending_online_selection() -> void:
	_online_pending_index = -1
	_online_pending_count = 0
	_online_pending_selection = -1
	_online_pending_request = null

func _finish_online_page(index: int, previous_count: int, previous_selection: int, request: RefCounted) -> void:
	var list: ItemList = bridge.catalog_panel.item_list
	var selected := list.get_selected_items()
	var current := selected[0] if not selected.is_empty() else -1
	var count := list.item_count
	if request == bridge.catalog_panel.prev_request and count > previous_count and current == previous_selection and get_viewport().gui_get_focus_owner() == list:
		_online_select(mini(index, count - 1), true)

func _collect_settings_controls(node: Node, result: Array[Control]) -> void:
	# Stop at each compound control so SpinBox line edits and popup internals
	# cannot become surprise navigation destinations.
	if node is HSlider or node is SpinBox or node is BaseButton:
		var control := node as Control
		if control.focus_mode != Control.FOCUS_NONE and control.is_visible_in_tree() and not (control is BaseButton and control.disabled): result.append(control)
		return
	for child in node.get_children(): _collect_settings_controls(child, result)

func _settings_controls() -> Array[Control]:
	var result: Array[Control] = []
	var panel: Control = bridge.game.settings_panel
	_collect_settings_controls(panel.get_node("ScrollContainer/VBox"), result)
	for name in ["defaults", "apply"]: _collect_settings_controls(panel.get_node(name), result)
	return result

func _settings_step(direction: int) -> void:
	var controls := _settings_controls()
	if controls.is_empty(): return
	var focused := get_viewport().gui_get_focus_owner()
	var index := controls.find(focused)
	if index < 0 and focused != null:
		for i in controls.size():
			if controls[i].is_ancestor_of(focused): index = i; break
	var next := clampi(index + direction, 0, controls.size() - 1) if index >= 0 else (0 if direction > 0 else controls.size() - 1)
	var target := controls[next]
	target.grab_focus()
	_ensure_setting_visible(target)
	_ensure_setting_visible.call_deferred(target)

func _ensure_setting_visible(target: Control) -> void:
	if not _settings_available() or get_viewport().gui_get_focus_owner() != target: return
	var scroll := bridge.game.settings_panel.get_node("ScrollContainer") as ScrollContainer
	var audio := scroll.get_node("VBox/audio")
	if audio.is_ancestor_of(target): scroll.scroll_vertical = 0
	elif target == bridge.game.settings_panel.disable_map_color_control:
		# The remaining spectator rows are disabled on Switch, but should still
		# be readable when reaching the last available setting.
		scroll.ensure_control_visible(bridge.game.settings_panel.spectator_hud_control)
	elif scroll.is_ancestor_of(target): scroll.ensure_control_visible(target)

func _action_step(direction: int) -> void:
	var choices: Array[Control] = [menu.songs_menu, menu.diff_menu, menu.get_node("Search_Button"), menu.playlist_selector, menu.get_node("LoadPlaylists_Button"), menu.delete_button, menu.get_node("Play_Button")]
	var usable: Array[Control] = []
	for control in choices:
		if control.is_visible_in_tree() and not (control is BaseButton and control.disabled): usable.append(control)
	if usable.is_empty(): return
	var index := usable.find(get_viewport().gui_get_focus_owner())
	usable[posmod(index + direction, usable.size())].grab_focus()

func _difficulty_step(direction: int) -> void:
	var list: ItemList = menu.diff_menu
	if list.item_count == 0: return
	var selected: PackedInt32Array = list.get_selected_items()
	var current := selected[0] if not selected.is_empty() else 0
	var target := clampi(current + direction, 0, list.item_count - 1)
	if target != current: menu._select_difficulty(target)
	list.ensure_current_is_visible()

func _select_step(direction: int) -> void:
	var count: int = menu.songs_menu.item_count
	if count == 0: return
	var target := clampi(_selected() + direction, 0, count - 1)
	if target != _selected(): menu._select_song(target)
	menu.songs_menu.grab_focus()
	menu.songs_menu.ensure_current_is_visible()
	_refresh()

func _cycle_sort() -> void:
	var selector: OptionButton = menu.playlist_selector
	if selector.item_count == 0: return
	var index := posmod(selector.selected + 1,selector.item_count)
	selector.select(index)
	selector.item_selected.emit(index)

func handle_input(event: InputEvent) -> bool:
	if event.is_action("switch_pause"):
		if event.is_released():
			_cam_shortcut_down = false
			return _home_visible() and bridge.saber_cam_receiver != null
		if _home_visible() and bridge.saber_cam_receiver != null:
			if not _cam_shortcut_down and not event.is_echo(): _toggle_saber_cam()
			_cam_shortcut_down = true
			return true
		_cam_shortcut_down = true
	if event is InputEventJoypadButton and event.button_index == JOY_BUTTON_BACK:
		var was_down := _sort_shortcut_down
		_sort_shortcut_down = event.pressed
		if _home_visible():
			if event.pressed and not was_down and available() and menu.delete_button.text != "Sure?": _cycle_sort()
			return true
	if _home_visible() and menu.delete_button.text == "Sure?":
		if event is InputEventJoypadMotion: return true
		if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_X, JOY_BUTTON_Y]:
			_shortcuts_down[event.button_index] = event.pressed
			return true
		if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN]: return true
	var active := available()
	var online := _catalog_available()
	var settings := _settings_available()
	var online_list: bool = online and get_viewport().gui_get_focus_owner() == bridge.catalog_panel.item_list
	if (online or settings) and event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_Y, JOY_BUTTON_X]:
		var key: int = event.button_index
		if event.pressed and not event.is_echo() and not _shortcuts_down[key]:
			_shortcuts_down[key] = true
			if online:
				if key == JOY_BUTTON_Y:
					bridge.catalog_panel._on_search_button_up()
				elif bridge.catalog_panel.item_selected >= 0:
					bridge.catalog_panel._on_download_button_up()
				else:
					bridge.catalog_panel.label.text = "Select a song first"
					bridge.catalog_panel.label.visible = true
			elif key == JOY_BUTTON_Y:
				bridge.game.settings_panel._on_apply_pressed()
			else:
				bridge.game.settings_panel._restore_defaults()
		elif not event.pressed:
			_shortcuts_down[key] = false
		return true
	if online_list and event.is_action_pressed("ui_accept") and not event.is_echo():
		var panel = bridge.catalog_panel
		if panel.item_selected < 0 and panel.item_list.item_count > 0: _online_select(0)
		panel.get_node("download" if panel.item_selected >= 0 else "search").grab_focus()
		return true
	if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN] and (settings or online_list):
		if event.pressed and not event.is_echo():
			var direction := 1 if event.button_index == JOY_BUTTON_DPAD_DOWN else -1
			if settings: _settings_step(direction)
			else: _online_step(direction)
		return true
	if online_list and event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		if event.pressed and not event.is_echo(): _online_page(1 if event.button_index == JOY_BUTTON_DPAD_RIGHT else -1)
		return true
	if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]:
		var button: int = event.button_index
		if not event.pressed:
			_shoulder_down[button] = false
			return _tabs_visible()
		if _tabs_available():
			if not _shoulder_down[button]: select_tab(clampi(current_tab() + (-1 if button == JOY_BUTTON_LEFT_SHOULDER else 1), 0, 2))
			_shoulder_down[button] = true
			return true
		_shoulder_down[button] = true
		return _tabs_visible()
	if event is InputEventJoypadMotion and event.axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
		var capture: bool = active or online_list or (settings and event.axis == JOY_AXIS_LEFT_Y)
		var strength := absf(event.axis_value)
		if strength <= 0.25:
			_axis_latched[event.axis] = false
			if event.axis == JOY_AXIS_LEFT_Y: _settings_repeat_direction = 0
		elif not capture: _axis_latched[event.axis] = true
		elif strength >= 0.65 and not _axis_latched[event.axis]:
			_axis_latched[event.axis] = true
			var direction := 1 if event.axis_value > 0 else -1
			var focused := get_viewport().gui_get_focus_owner()
			if settings:
				_settings_step(direction)
				_settings_repeat_direction = direction
				_settings_repeat_wait = 0.45
			elif online_list:
				if event.axis == JOY_AXIS_LEFT_X: _online_page(direction)
				else: _online_step(direction)
			elif focused == menu.songs_menu:
				if event.axis == JOY_AXIS_LEFT_X: page(direction)
				else: _select_step(direction)
			elif focused == menu.diff_menu and event.axis == JOY_AXIS_LEFT_Y:
				_difficulty_step(direction)
			else: _action_step(direction)
		return capture
	if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_X, JOY_BUTTON_Y] and not event.pressed:
		_shortcuts_down[event.button_index] = false
		return active
	if not active: return false
	if event is InputEventJoypadButton and event.pressed and not event.is_echo():
		if event.button_index in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
			page(-1 if event.button_index == JOY_BUTTON_DPAD_LEFT else 1)
			return true
		if event.button_index in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN] and get_viewport().gui_get_focus_owner() != menu.diff_menu:
			var choices: Array[Control] = [menu.songs_menu, menu.get_node("Search_Button"), menu.playlist_selector, menu.get_node("LoadPlaylists_Button"), menu.delete_button, menu.get_node("Play_Button")]
			var usable: Array[Control] = []
			for control in choices:
				if control.is_visible_in_tree() and not (control is BaseButton and control.disabled): usable.append(control)
			if not usable.is_empty():
				var index := usable.find(get_viewport().gui_get_focus_owner())
				usable[posmod(index + (1 if event.button_index == JOY_BUTTON_DPAD_DOWN else -1), usable.size())].grab_focus()
			return true
		if event.button_index in [JOY_BUTTON_Y, JOY_BUTTON_X]:
			_shortcuts_down[event.button_index] = true
			return true
	if event is InputEventKey:
		var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if key in [KEY_PAGEUP, KEY_PAGEDOWN, KEY_LEFT, KEY_RIGHT]:
			if event.pressed and not event.echo: page(-1 if key in [KEY_PAGEUP, KEY_LEFT] else 1)
			return true
	return false
