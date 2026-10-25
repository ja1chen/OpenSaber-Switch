extends SceneTree
var game
var bridge
var out := "/workspace/scratch/ac0c01ec848a/saber-y-toggle/evidence/render"
const TITLE := "春江花月夜・龍與星空"
func frames(n: int=3) -> void:
 for i in n: await process_frame
func shot(name: String) -> void:
 await frames();await RenderingServer.frame_post_draw
 root.get_texture().get_image().save_png(out+"/"+name+".png")
func _initialize() -> void: call_deferred("run")
func run() -> void:
 DirAccess.make_dir_recursive_absolute(out)
 game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
 await frames(60);bridge=game.get_node("SwitchAdapter")
 var info=game.menu._all_songs[0];info.song_name=TITLE;info.song_author_name="中文演示作者";info.level_author_name="原创测试"
 game.menu.refresh_playlist();game.menu._select_song(0);await shot("01-local-title")
 var cat=bridge.catalog_panel;cat.allow_music_requests=false
 var song=load("res://game/ui/BeatSaverPanel/BeatSaverPanel.gd").BeatSaverSongInfo.new({"name":TITLE,"description":"Offline metadata fixture. No third-party song downloaded.","metadata":{"songName":TITLE,"songAuthorName":"中文演示作者","levelAuthorName":"原创测试","duration":60},"versions":[{"diffs":[{"difficulty":"Easy"}],"previewURL":""}]})
 cat.song_data.clear();cat.song_data.append(song);cat.item_list.clear();cat.item_list.add_item(TITLE);cat._on_ItemList_item_selected(0)
 game.show_MapSourceDialogs(true);bridge.source_canvas._hide();bridge.catalog_canvas._show();await shot("02-online-title")
 game.show_MapSourceDialogs(false)
 await game.start_map(info,info.difficulty_beatmaps[0]);await frames(50);await shot("03-playing-no-hint")
 game._transition_game_state(game.gamestate_paused);await frames(3);await shot("04-paused-title-hint")
 bridge._select_control_mode("accel");await frames(3);await shot("05-paused-accel-status")
 bridge._select_control_mode("shoulder");await frames(3);await shot("06-paused-original")
 game._on_song_ended();await frames(200);await shot("07-result-title-no-hint")
 print("CONTROLS_RENDER_DONE");bridge.request_exit()
