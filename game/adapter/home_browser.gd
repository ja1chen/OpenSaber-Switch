extends Node
## TV-only main-menu layout and bounded page navigation. Existing song loading,
## filtering, sorting and difficulty selection remain owned by MainMenu.
var bridge
var menu
var toolbar := Control.new()
var previous := Button.new()
var next := Button.new()
var page_label := Label.new()
var _stick_latched := false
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
	toolbar.position = Vector2(18,24)
	toolbar.size = Vector2(1220,56)
	toolbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bridge.layer.add_child(toolbar)
	bridge.layer.move_child(toolbar,0)
	# Preserve node paths and existing signal connections on original buttons.
	_place(menu.get_node("Settings_Button"),Rect2(568,30,140,44))
	_place(bridge.upload_button,Rect2(724,30,190,44))
	_place(bridge.catalog_button,Rect2(930,30,190,44))
	_place(menu.get_node("Exit_Button"),Rect2(1136,30,102,44))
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
	menu.get_node("LoadPlaylists_Button").text = "Refresh"
	_home(menu.get_node("LoadPlaylists_Button"),Rect2(16,488,150,44))
	_home(menu.delete_button,Rect2(178,488,150,44))
	_home(menu.get_node("Play_Button"),Rect2(340,488,352,44))
	menu.get_node("upload_url").hide()
	var version: Label = menu.get_node("version")
	version.grow_horizontal = Control.GROW_DIRECTION_END
	version.grow_vertical = Control.GROW_DIRECTION_END
	version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_place(version,Rect2(998,676,240,24))
	version.add_theme_color_override("font_color",Color("8292a5"))
	previous.name = "PreviousSongPage"; previous.text = "Prev"
	next.name = "NextSongPage"; next.text = "Next"
	for button in [previous,next]:
		button.add_theme_font_size_override("font_size",roundi(16.0/menu.scale.x))
		menu.add_child(button)
	_home(previous,Rect2(16,448,100,30))
	_home(next,Rect2(436,448,100,30))
	page_label.name = "SongPageStatus"
	page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	page_label.add_theme_font_size_override("font_size",roundi(14.0/menu.scale.x))
	page_label.add_theme_color_override("font_color",Color("8292a5"))
	page_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_child(page_label)
	_home(page_label,Rect2(128,448,296,30))
	previous.pressed.connect(page.bind(-1))
	next.pressed.connect(page.bind(1))
	_stick_latched = absf(Input.get_joy_axis(0,JOY_AXIS_RIGHT_Y))>0.25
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
	return [menu.get_node("Settings_Button"),bridge.upload_button,bridge.catalog_button,menu.get_node("Exit_Button"),
		menu.get_node("Search_Button"),menu.playlist_selector,menu.songs_menu,menu.diff_menu,previous,next,
		menu.get_node("LoadPlaylists_Button"),menu.delete_button,menu.get_node("Play_Button")]

func _home_visible() -> bool:
	return bridge.initialized and bridge.game._startup_intro.finished and bridge.game.gamestate==bridge.game.gamestate_mapselection and not bridge.game.map_source_dialogs.visible and not bridge.lan_panel.visible

func available() -> bool:
	return _home_visible() and not bridge.game._map_start_in_progress and not bridge.game.highscore_keyboard.visible and not menu.playlist_selector.get_popup().visible

func _process(_delta: float) -> void:
	if menu == null: return
	toolbar.visible = _home_visible()
	var active := available()
	if active and not _was_available: _stick_latched = absf(Input.get_joy_axis(0,JOY_AXIS_RIGHT_Y))>0.25
	_was_available = active
	if not toolbar.visible: return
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
	previous.disabled = count==0 or current==0
	next.disabled = count==0 or current>=pages-1
	page_label.text = "Page %d/%d | R-stick Up/Down" % [current+1,pages] if count>0 else "No songs"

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

func handle_input(event: InputEvent) -> bool:
	var active := available()
	if event is InputEventJoypadMotion and event.axis==JOY_AXIS_RIGHT_Y:
		var strength := absf(event.axis_value)
		if strength<=0.25:
			_stick_latched = false
		elif not active:
			_stick_latched = true # A held stick cannot page after closing another screen.
		elif strength>=0.65 and not _stick_latched:
			_stick_latched = true
			page(1 if event.axis_value>0 else -1)
		return active
	if active and event is InputEventKey:
		var key: int = event.physical_keycode if event.physical_keycode!=0 else event.keycode
		if key in [KEY_PAGEUP,KEY_PAGEDOWN]:
			if event.pressed and not event.echo: page(-1 if key==KEY_PAGEUP else 1)
			return true
	return false
