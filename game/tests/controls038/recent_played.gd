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
	while not game._startup_intro.finished: await frames(1)
	var menu = game.menu
	var history = root.get_node("PlayCount")
	var songs = menu._all_songs.duplicate()
	check(songs.size() >= 3, "original library available")
	var a = songs[0];var b = songs[1];var c = songs[2]
	var old = {a.get_key(): {"1": 2, "3": 4}}
	var file = FileAccess.open(history.PLAY_COUNT_FILEPATH, FileAccess.WRITE);file.store_string(JSON.stringify(old));file.close()
	history.clear_table();history.load_table()
	check(history.get_total_play_count(a) == 6 and history.get_play_count(a, 3) == 4, "legacy counts preserved")
	check(history.get_last_played(a) == 0, "legacy entries have unknown last play")
	check(menu.playlist_selector.get_item_text(3) == "Recently Played", "sort option appended without changing existing IDs")
	menu.playlist_selector.select(3);menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref == songs, "never played order stable")
	history.mark_played(b)
	check(history.get_last_played(b) > 0, "accepted start records timestamp")
	check(history.get_total_play_count(b) == 0, "starting does not increment completion count")
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref[0] == b, "recent song comes first")
	history._pc_table[a.get_key()]["_last_played"] = history.get_last_played(b) + 10
	history.save_table();history.clear_table();history.load_table()
	check(history.get_total_play_count(a) == 6, "timestamp never contributes to totals after reload")
	history.increment_play_count(a, 3)
	check(history.get_total_play_count(a) == 7 and history.get_play_count(a, 3) == 5, "completion increments original counter")
	game.gamestate_mapselection._ready(game);await frames(45)
	check(menu._currently_selected_songlist_ref[0] == a and menu._currently_selected_songlist_ref[1] == b, "return refreshes recent ordering from persisted history")
	check(menu._currently_selected_songlist_ref[2] == c, "unknown history sorts after played songs")
	history._pc_table[b.get_key()]["_last_played"] = history.get_last_played(a)
	menu.refresh_playlist();await frames(45)
	check(menu._currently_selected_songlist_ref[0] == a, "equal timestamps retain normal library order")
	history._pc_table[c.get_key()] = {"_last_played": "invalid"}
	check(history.get_last_played(c) == 0, "invalid timestamp ignored")
	history.remove_map(a);history.clear_table();history.load_table()
	check(history.get_last_played(a) == 0 and history.get_total_play_count(a) == 0, "deleting record clears timestamp and counters")
	var source: String = FileAccess.get_file_as_string("res://game/BeepSaber_Game.gd")
	check(source.find("PlayCount.mark_played(info)") > source.find("if song_player.stream == null:"), "failed audio load returns before recording play")
	check(source.count("PlayCount.mark_played(info)") == 1, "single accepted-start hook shared by play and repeat")
	var browser = game.get_node("SwitchAdapter").home_browser
	check(browser.page_size() > 0 and browser.available(), "pagination available with recent view")
	songs.clear();menu._all_songs = songs;menu.refresh_playlist();await frames(45)
	check(menu.songs_menu.item_count == 0, "empty library supported")
	print("RECENT_PLAYED_RESULT "+JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free();await frames();quit(0 if failures.is_empty() else 1)
