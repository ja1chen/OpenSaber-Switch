extends SceneTree
var game
var bridge
var browser
var checks := 0
var failures: Array[String] = []
var screenshot_dir := ""
var page_step := 0
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok: failures.append(label);push_error(label)
func frames(n: int=3) -> void:
	for i in n: await process_frame;await physics_frame
func tap(button: JoyButton) -> void:
	var event:=InputEventJoypadButton.new();event.button_index=button;event.pressed=true;Input.parse_input_event(event);await frames()
	event=InputEventJoypadButton.new();event.button_index=button;Input.parse_input_event(event);await frames()
func stick(value: float) -> void:
	var event:=InputEventJoypadMotion.new();event.axis=JOY_AXIS_RIGHT_Y;event.axis_value=value;Input.parse_input_event(event);await frames()
func key(code: Key,echo: bool=false) -> void:
	var event:=InputEventKey.new();event.physical_keycode=code;event.pressed=true;event.echo=echo;Input.parse_input_event(event);await frames()
	event=InputEventKey.new();event.physical_keycode=code;Input.parse_input_event(event);await frames()
func selected() -> int:
	var values: PackedInt32Array=game.menu.songs_menu.get_selected_items()
	return values[0] if not values.is_empty() else -1
func shot(name: String) -> void:
	if screenshot_dir.is_empty():return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(screenshot_dir.path_join(name+".png"))
func walk_reading_order() -> void:
	var controls: Array=[]
	for control in bridge.menu_controls:
		if control.is_visible_in_tree() and not (control is BaseButton and control.disabled):controls.append(control)
	controls.sort_custom(func(a,b):return a.get_global_rect().position.y<b.get_global_rect().position.y)
	var rows: Array=[]
	for control in controls:
		if rows.is_empty() or control.get_global_rect().position.y-rows[-1][0].get_global_rect().position.y>12:rows.append([])
		rows[-1].append(control)
	var order: Array=[]
	for row in rows:
		row.sort_custom(func(a,b):return a.get_global_rect().position.x<b.get_global_rect().position.x)
		order.append_array(row)
	order[0].grab_focus();await frames()
	for i in order.size():
		await tap(JOY_BUTTON_DPAD_RIGHT)
		check(root.gui_get_focus_owner()==order[(i+1)%order.size()],"right follows new visual order "+str(i))
	for i in order.size():
		await tap(JOY_BUTTON_DPAD_LEFT)
		check(root.gui_get_focus_owner()==order[posmod(-i-1,order.size())],"left reverses new visual order "+str(i))
func click(position: Vector2) -> void:
	var motion:=InputEventMouseMotion.new();motion.position=position;motion.global_position=position;Input.parse_input_event(motion);await frames()
	var event:=InputEventMouseButton.new();event.button_index=MOUSE_BUTTON_LEFT;event.position=position;event.global_position=position;event.pressed=true;Input.parse_input_event(event);await frames()
	event=InputEventMouseButton.new();event.button_index=MOUSE_BUTTON_LEFT;event.position=position;event.global_position=position;Input.parse_input_event(event);await frames()
func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="):screenshot_dir=arg.trim_prefix("--screenshots=")
	call_deferred("run")
func run() -> void:
	if DisplayServer.get_name()!="headless":root.always_on_top=true;root.grab_focus()
	game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	while not game._startup_intro.finished:await frames(1)
	bridge=game.get_node("SwitchAdapter");browser=bridge.home_browser
	var menu=game.menu
	var body: Rect2=menu.get_global_rect()
	check(body.position.is_equal_approx(Vector2(292,104)) and body.size.is_equal_approx(Vector2(946,548)),"main panel has dedicated content bounds")
	check(game.highscore_canvas.ui_control.get_global_rect().position.y==body.position.y and is_equal_approx(game.highscore_canvas.ui_control.get_global_rect().size.y,body.size.y),"leaderboard aligns with content panel")
	check(not browser.toolbar is Panel and browser.toolbar.get_child_count()==0,"no extra toolbar border or branding text")
	for control in [menu.get_node("Settings_Button"),bridge.upload_button,bridge.catalog_button,menu.get_node("Exit_Button")]:
		check(control.get_global_rect().end.y<body.position.y,"global action is in top row: "+str(control.name))
	var details: Label=menu.get_node("SongInfo_Label")
	check(details.get_global_rect().position.x>=1000 and details.get_global_rect().end.x<=body.end.x,"details confined to right column")
	for control in [menu.get_node("LoadPlaylists_Button"),menu.delete_button,menu.get_node("Play_Button")]:
		check(control.get_global_rect().position.y>=592 and control.get_global_rect().end.x<details.get_global_rect().position.x,"song action stays below list columns: "+str(control.name))
	check(not menu.get_node("LoadPlaylists_Button").get_global_rect().intersects(menu.delete_button.get_global_rect()),"Refresh and Delete do not overlap")
	check(menu.get_node("version").get_global_rect().position.y>body.end.y,"version is a separate footer")
	await shot("01-main")
	if DisplayServer.get_name()!="headless":
		await click(menu.get_node("Settings_Button").get_global_rect().get_center())
		check(game.gamestate==game.gamestate_settings,"top-row Settings remains clickable outside main panel bounds")
		bridge._cancel();await frames()
	var original=menu._all_songs.duplicate()
	var source=original[0]
	var metadata: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(source.filepath+"Info.dat"))
	var songs=original.duplicate();songs.clear()
	for i in 37:
		var info=load("res://game/BeatmapInfo/MapInfo.gd").new_v2(metadata,source.filepath)
		info.song_name="Browser fixture %02d"%(i+1);songs.append(info)
	menu._set_cur_playlist(songs);await frames(45)
	page_step=browser.page_size()
	check(page_step>=5 and page_step<=12,"page step fits one screen rather than one song")
	check(selected()==0 and browser.previous.disabled and not browser.next.disabled,"first page state")
	await shot("02-page-one")
	await walk_reading_order()
	await stick(0.3);check(selected()==0,"right stick ignores small deflection")
	await stick(0.9);check(selected()==page_step and menu.current_selected==page_step,"right stick down selects first song on next page through real menu")
	check(details.text.contains(songs[page_step].song_name),"paged selection updates actual song details")
	await stick(0.95);check(selected()==page_step,"held stick cannot repeat pages")
	await stick(0);await stick(-0.9);check(selected()==0,"right stick up returns to previous page")
	await stick(0)
	browser.next.grab_focus();await tap(JOY_BUTTON_B)
	check(selected()==page_step and root.gui_get_focus_owner()==menu.songs_menu,"A on Next pages and returns focus to songs")
	if DisplayServer.get_name()!="headless":
		var top: float=menu.songs_menu.get_item_rect(page_step,false).position.y-menu.songs_menu.get_v_scroll_bar().value
		check(top<8,"new page is aligned to list top")
	await shot("03-page-two")
	await key(KEY_PAGEDOWN);check(selected()==page_step*2,"Page Down keyboard shortcut")
	await key(KEY_PAGEDOWN,true);check(selected()==page_step*2,"keyboard repeat does not double page")
	await key(KEY_PAGEUP);check(selected()==page_step,"Page Up keyboard shortcut")
	for i in 10:browser.page(1)
	await frames()
	var last_page:=floori(36.0/page_step)*page_step
	check(selected()==last_page and browser.next.disabled,"last partial page clamps and disables Next")
	browser.page(1);check(selected()==last_page,"paging past end is a no-op")
	await shot("04-last-page")
	for i in 10:browser.page(-1)
	check(selected()==0 and browser.previous.disabled,"paging before first page clamps")
	game._settings_button();await frames();await stick(0.9)
	check(selected()==0 and not browser.toolbar.is_visible_in_tree(),"settings ignore song paging and hide main toolbar")
	game._main_menu_button();await frames();await stick(0.95)
	check(selected()==0,"held stick after closing settings does not page")
	await stick(0);await stick(0.9);check(selected()==page_step,"returning stick to center rearms page action")
	await stick(0)
	var saved:=selected()
	menu.playlist_selector.show_popup();await frames();await key(KEY_PAGEDOWN)
	check(selected()==saved,"sort popup owns Page Down")
	menu.playlist_selector.get_popup().hide();await frames()
	menu._on_Search_Button_button_up();await frames()
	var keyboard_selection:=selected()
	await stick(0.9)
	check(selected()==keyboard_selection,"search keyboard owns input instead of paging songs")
	bridge._cancel();await stick(0)
	menu._set_cur_playlist(songs);await frames(45)
	menu.get_node("Search_Button/Label").text="A long search query that must not overlap sorting"
	await frames()
	check(menu.get_node("Search_Button").get_global_rect().grow(1).encloses(menu.get_node("Search_Button/Label").get_global_rect()),"active query stays inside Search control")
	await shot("05-search-header")
	menu.get_node("Search_Button/Label").text=""
	songs[0].song_name="春江花月夜：电视歌曲详情与分页预览"
	songs[0].level_author_name="自制测试谱面，较长的中文说明用于检查换行"
	menu._select_song(0);await frames()
	check(details.get_global_rect().end.y<menu.get_node("version").get_global_rect().position.y,"long CJK details do not intrude into footer")
	check(details.text==details.tooltip_text,"full current details remain available in tooltip")
	await shot("06-long-details")
	var small=original.duplicate();menu._set_cur_playlist(small);await frames(45)
	check(browser.previous.disabled and browser.next.disabled,"short list disables both page buttons")
	var empty=original.duplicate();empty.clear();menu._set_cur_playlist(empty);await frames()
	browser.page(1);await stick(0.9);await stick(0)
	check(browser.page_label.text=="No songs" and browser.previous.disabled and browser.next.disabled,"empty list is safe")
	menu._set_cur_playlist(songs);await frames(45);browser.page(1)
	var reversed=songs.duplicate();reversed.reverse();menu._set_cur_playlist(reversed);await frames(45);browser.page(-1);browser.page(1)
	check(details.text.contains(reversed[page_step].song_name),"paging uses current sorted view")
	menu._set_cur_playlist(original);await frames(45)
	await game.start_map(original[0],original[0].difficulty_beatmaps[0]);await frames()
	var current_before:=selected();await stick(0.9);await key(KEY_PAGEDOWN)
	check(selected()==current_before and bridge.recenter_direction=="diagonal" and bridge.control_mode=="dynamic","gameplay ignores paging and preserves motion controls")
	print("HOME_BROWSER_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"page_size":page_step,"fixture_songs":37,"rendered":DisplayServer.get_name()!="headless","hardware_verified":false}))
	bridge.request_exit()
