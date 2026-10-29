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
var action_hint := Label.new()
var stick_hint := Label.new()
var footer := Control.new()
var version_label := Label.new()
var settings_note := Label.new()
var stick_icon = preload("res://switch_adapter/left_stick_icon.gd").new()
var _tab_style_index := -1
var _shortcuts_down := {JOY_BUTTON_Y: false, JOY_BUTTON_X: false}
var _axis_latched := {JOY_AXIS_LEFT_X: false, JOY_AXIS_LEFT_Y: false}
var _shoulder_down := {JOY_BUTTON_LEFT_SHOULDER: false, JOY_BUTTON_RIGHT_SHOULDER: false}
var _was_available := false
var _last_page_state := ""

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
	_home(menu.playlist_selector,Rect2(136,16,400,32))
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
	menu.get_node("LoadPlaylists_Button").text = "X  Refresh"
	menu.delete_button.text = "Y  Delete"
	menu.get_node("Play_Button").hide()
	_home(menu.get_node("LoadPlaylists_Button"),Rect2(16,488,165,44))
	_home(menu.delete_button,Rect2(193,488,165,44))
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
	stick_hint.name = "LeftStickHint"
	stick_hint.position = Vector2(931, 12)
	stick_hint.size = Vector2(150, 28)
	stick_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	stick_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	stick_hint.add_theme_font_size_override("font_size", 14)
	stick_hint.add_theme_color_override("font_color", Color("aebdcb"))
	stick_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(stick_hint)
	action_hint.name = "HomeConfirmCancel"
	action_hint.position = Vector2(1081, 12)
	action_hint.size = Vector2(157, 28)
	action_hint.text = "Ⓐ OK  Ⓑ Cancel"
	action_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	action_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	action_hint.add_theme_font_size_override("font_size", 14)
	action_hint.add_theme_color_override("font_color", Color("eef4fa"))
	action_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(action_hint)
	# Outlines retain legibility over the stage without an opaque strip.
	for label in [version_label, settings_note, stick_hint, action_hint]:
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 3)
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

func controls() -> Array[Control]:
	return [menu.get_node("Search_Button"),menu.playlist_selector,menu.songs_menu,menu.diff_menu,
		menu.get_node("LoadPlaylists_Button"),menu.delete_button]

func _home_visible() -> bool:
	return bridge.initialized and bridge.game._startup_intro.finished and bridge.game.gamestate==bridge.game.gamestate_mapselection and not bridge.game.map_source_dialogs.visible and not bridge.lan_panel.visible

func available() -> bool:
	return _home_visible() and not bridge.game._map_start_in_progress and not bridge.game.highscore_keyboard.visible and not menu.playlist_selector.get_popup().visible

func _process(_delta: float) -> void:
	if menu == null: return
	toolbar.visible = _tabs_visible()
	footer.visible = toolbar.visible
	if toolbar.visible:
		var current := current_tab()
		version_label.text = menu.get_node("version").text
		settings_note.text = "Apply saves · L/R cancels" if current == 2 else ""
		var focused := get_viewport().gui_get_focus_owner()
		if current == 0 and not bridge.game.highscore_keyboard.visible and not menu.playlist_selector.get_popup().visible:
			if focused == menu.songs_menu: stick_hint.text = "↑↓ Songs  ↔ Pages"
			elif focused == menu.diff_menu: stick_hint.text = "↑↓ Diff  ↔ Actions"
			else: stick_hint.text = "↑↓ Select  ↔ Actions"
		elif current == 2: stick_hint.text = "↑↓ Select  ↔ Adjust"
		else: stick_hint.text = "↑↓↔ Navigate"
		if current != _tab_style_index: _refresh_tab_style()
	var active := available()
	if active and not _was_available:
		for axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]: _axis_latched[axis] = absf(Input.get_joy_axis(0, axis)) > 0.25
	_was_available = active
	if not toolbar.visible: return
	if menu.delete_button.text == "Delete": menu.delete_button.text = "Y  Delete"
	var query: String = menu.get_node("Search_Button/Label").text
	menu.get_node("Search_Button").text = "Search" if query.is_empty() else ""
	menu.get_node("Search_Button").tooltip_text = "Search songs" if query.is_empty() else "Filter: "+query
	_refresh()

func page_size() -> int:
	var list: ItemList = menu.songs_menu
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
	return bridge.initialized and bridge.game._startup_intro.finished and bridge.game.gamestate in [bridge.game.gamestate_mapselection, bridge.game.gamestate_settings] and not bridge.lan_panel.visible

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
		bridge.cut_feedback("Finish or cancel the active transfer first", 0, false)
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

func _action_step(direction: int) -> void:
	var choices: Array[Control] = [menu.songs_menu, menu.diff_menu, menu.get_node("Search_Button"), menu.playlist_selector, menu.get_node("LoadPlaylists_Button"), menu.delete_button]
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

func handle_input(event: InputEvent) -> bool:
	if _home_visible() and menu.delete_button.text == "Sure?":
		if event is InputEventJoypadMotion: return true
		if event is InputEventJoypadButton and event.button_index == JOY_BUTTON_X:
			if event.pressed and not _shortcuts_down[JOY_BUTTON_X]: menu._on_Delete_Button_button_up()
			_shortcuts_down[JOY_BUTTON_X] = event.pressed
			return true
		if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_Y, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN]: return true
	var active := available()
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
		var strength := absf(event.axis_value)
		if strength <= 0.25: _axis_latched[event.axis] = false
		elif not active: _axis_latched[event.axis] = true
		elif strength >= 0.65 and not _axis_latched[event.axis]:
			_axis_latched[event.axis] = true
			var direction := 1 if event.axis_value > 0 else -1
			var focused := get_viewport().gui_get_focus_owner()
			if focused == menu.songs_menu:
				if event.axis == JOY_AXIS_LEFT_X: page(direction)
				else: _select_step(direction)
			elif focused == menu.diff_menu and event.axis == JOY_AXIS_LEFT_Y:
				_difficulty_step(direction)
			else: _action_step(direction)
		return active
	if event is InputEventJoypadButton and event.button_index in [JOY_BUTTON_X, JOY_BUTTON_Y] and not event.pressed:
		_shortcuts_down[event.button_index] = false
		return active
	if not active: return false
	if event is InputEventJoypadButton and event.pressed and not event.is_echo():
		if event.button_index in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
			page(-1 if event.button_index == JOY_BUTTON_DPAD_LEFT else 1)
			return true
		if event.button_index in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN] and get_viewport().gui_get_focus_owner() != menu.diff_menu:
			var choices: Array[Control] = [menu.songs_menu, menu.get_node("Search_Button"), menu.playlist_selector, menu.get_node("LoadPlaylists_Button"), menu.delete_button]
			var usable: Array[Control] = []
			for control in choices:
				if control.is_visible_in_tree() and not (control is BaseButton and control.disabled): usable.append(control)
			if not usable.is_empty():
				var index := usable.find(get_viewport().gui_get_focus_owner())
				usable[posmod(index + (1 if event.button_index == JOY_BUTTON_DPAD_DOWN else -1), usable.size())].grab_focus()
			return true
		if event.button_index in [JOY_BUTTON_Y, JOY_BUTTON_X]:
			if not _shortcuts_down[event.button_index]:
				_shortcuts_down[event.button_index] = true
				if event.button_index == JOY_BUTTON_Y:
					menu._on_LoadPlaylists_Button_pressed()
				elif not menu.delete_button.disabled:
					menu._on_Delete_Button_button_up()
					menu.delete_button.grab_focus()
			return true
	if event is InputEventKey:
		var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if key in [KEY_PAGEUP, KEY_PAGEDOWN, KEY_LEFT, KEY_RIGHT]:
			if event.pressed and not event.echo: page(-1 if key in [KEY_PAGEUP, KEY_LEFT] else 1)
			return true
	return false
