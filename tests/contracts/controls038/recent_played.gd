extends SceneTree
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label);push_error(label)
func frames(n: int = 3) -> void:
	for i in n: await process_frame;await physics_frame
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var game = load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	while not game._startup_loading.finished: await frames(1)
	var menu = game.menu
	var history = root.get_node("PlayCount")
	var songs = menu._all_songs.duplicate()
	check(songs.size() >= 3, "original library available")
	var a = songs[0];var b = songs[1];var c = songs[2]
	var old = {a.get_key(): {"1": 2, "3": 4}, b.get_key(): {"_last_played": 0}, c.get_key(): {"_last_played": 0}}
	var file = FileAccess.open(history.PLAY_COUNT_FILEPATH, FileAccess.WRITE);file.store_string(JSON.stringify(old));file.close()
	history.clear_table();history.load_table()
	check(history.get_total_play_count(a) == 6 and history.get_play_count(a, 3) == 4, "legacy counts preserved")
	check(history.get_last_played(a) == 0 and history.get_last_played(b) == 0, "missing and zero legacy timestamps have unknown last play")
	check(menu.playlist_selector.get_item_text(3) == "Recently Played", "sort option appended without changing existing IDs")
	menu.playlist_selector.select(3);menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref == songs, "missing and zero history retain library order")
	history._pc_table[a.get_key()]["_last_played"] = 100.0
	history._pc_table[b.get_key()] = {"_last_played": 200.0}
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref.slice(0,3) == [b,a,c], "legacy timestamps remain ordered with unknown songs last")
	# The deployed NX engine returns zero for Unix time. Exercise successive
	# accepted starts with that exact value, including across a table reload.
	history._record_played_at(a,0.0)
	history._record_played_at(c,0.0)
	check(history.get_last_played_order(a) == 1.0 and history.get_last_played_order(c) == 2.0, "zero-clock starts receive distinct increasing order")
	check(history.get_last_played(a) == 100.0 and history.get_last_played(c) == 0.0, "zero clock preserves a valid old timestamp without inventing one")
	check(history.get_total_play_count(a) == 6 and history.get_total_play_count(c) == 0, "start ordering never changes completion counts")
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref.slice(0,3) == [c,a,b], "zero-clock starts sort ahead of legacy timestamps")
	history.clear_table();history.load_table()
	game.gamestate_mapselection._ready(game);await frames(45)
	check(menu._currently_selected_songlist_ref.slice(0,3) == [c,a,b], "zero-clock order survives reload and refreshes on return")
	history._record_played_at(b,0.0)
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref.slice(0,3) == [b,c,a] and history.get_last_played(b) == 200.0, "playing an older song moves it to the front")
	history._record_played_at(a,0.0)
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref.slice(0,3) == [a,b,c], "replaying a previously ordered song moves it to the front")
	history.increment_play_count(a, 3)
	check(history.get_total_play_count(a) == 7 and history.get_play_count(a, 3) == 5, "completion increments original counter")
	for song in [a,b,c]: history._pc_table[song.get_key()].erase("_last_played_order")
	history._pc_table[a.get_key()]["_last_played"] = 200.0
	history._pc_table[c.get_key()]["_last_played"] = "invalid"
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref.slice(0,3) == [a,b,c], "equal legacy timestamps retain library order")
	check(history.get_last_played(c) == 0 and history.get_last_played_order(c) == 0, "invalid or absent legacy values remain unknown")
	var before_unix := Time.get_unix_time_from_system()
	await game.start_map(b,b.difficulty_beatmaps[0]);await frames(8)
	var after_unix := Time.get_unix_time_from_system()
	var recorded_unix: float = history.get_last_played(b)
	check(game.gamestate == game.gamestate_playing and history.get_last_played_order(b) > 0 and history.get_total_play_count(b) == 0, "actual song start saves an order without incrementing completions")
	check(recorded_unix >= floor(before_unix) and recorded_unix <= ceil(after_unix), "song start records the current UTC Unix time")
	game._main_menu_button();await frames(45)
	check(menu._currently_selected_songlist_ref[0] == b, "returning from a started song refreshes Recently Played")
	history.remove_map(a);history.clear_table();history.load_table()
	check(history.get_last_played(a) == 0 and history.get_last_played_order(a) == 0 and history.get_total_play_count(a) == 0, "deleting record clears history and counters")
	check(history.get_last_played(b) == recorded_unix and history.get_last_played_order(b) > 0, "timestamp and order survive saving and loading")
	var source: String = FileAccess.get_file_as_string("res://game/BeepSaber_Game.gd")
	check(source.find("PlayCount.mark_played(info)") > source.find("if song_player.stream == null:"), "failed audio load returns before recording play")
	check(source.count("PlayCount.mark_played(info)") == 1, "single accepted-start hook shared by play and repeat")
	var browser = game.get_node("SwitchAdapter").home_browser
	check(browser.page_size() > 0 and browser.available(), "pagination available with recent view")
	songs.clear();menu._all_songs = songs;menu.refresh_playlist();await frames(45)
	check(menu.songs_menu.item_count == 0, "empty library supported")
	print("RECENT_PLAYED_RESULT "+JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free();await frames();quit(0 if failures.is_empty() else 1)
