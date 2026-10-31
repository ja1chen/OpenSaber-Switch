extends SceneTree
var game
var bridge
var failures: Array[String] = []
var checks := 0
const TITLE := "春江花月夜・龍與星空 / 中文曲名 2026"
func check(value: bool, label: String) -> void:
 checks += 1
 if not value: failures.append(label); push_error(label)
func frames(n: int = 2) -> void:
 for i in n: await process_frame; await physics_frame
func no_system(font: Font, visited: Dictionary = {}) -> bool:
 if visited.has(font.get_instance_id()): return true
 visited[font.get_instance_id()]=true
 if font is FontFile and font.allow_system_fallback: return false
 if font is FontVariation and not no_system(font.base_font,visited): return false
 for fallback in font.fallbacks:
  if not no_system(fallback,visited): return false
 return true
func _initialize() -> void: call_deferred("run")
func run() -> void:
 game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
 await frames(50);bridge=game.get_node("SwitchAdapter")
 check(bridge.initialized,"bridge initialized")
 check(not bridge.hint.visible,"menu bottom hint hidden")
 var font: FontFile=bridge.song_title_fonts.cjk
 check(font!=null and not font.allow_system_fallback,"bundled CJK loaded, no system fallback")
 check(not font.multichannel_signed_distance_field,"no whole-set MSDF baking")
 var missing: Array[int]=[]
 for i in TITLE.length():
  if not font.has_char(TITLE.unicode_at(i)): missing.append(TITLE.unicode_at(i))
 check(missing.is_empty(),"simplified/traditional/mixed sample glyph coverage")
 check(not font.has_char(0x10ffff),"unsupported scalar negative control")
 check(font.get_supported_chars().length()==44810,"full SC face, not title-only subset")
 var adapter=bridge.song_title_fonts
 var proxy=FontFile.new()
 var latin=load("res://OQ_Toolkit/OQ_UI2D/theme/RobotoMono-Medium.ttf")
 proxy.fallbacks=[latin,latin]
 proxy.set_cache_ascent(0,24,0.0);proxy.set_cache_descent(0,24,0.0)
 var clean=adapter._wrap(proxy)
 check(clean is FontVariation and clean.base_font is FontFile and not clean.base_font.data.is_empty(),"empty cached proxy replaced with real font face")
 check(clean.get_ascent(24)>0 and clean.get_descent(24)>0,"discard zero metrics from serialized proxy")
 check(clean.get_string_size("OpenSaber",HORIZONTAL_ALIGNMENT_LEFT,-1,24).is_equal_approx(latin.get_string_size("OpenSaber",HORIZONTAL_ALIGNMENT_LEFT,-1,24)),"preserve original Latin face and size")
 var results=adapter._get_cjk("results")
 check(results!=font and results.data==font.data,"UI and result share only immutable font bytes")
 check(results.get_rids()[0]!=font.get_rids()[0],"independent native glyph caches for UI and result")
 var metrics=font.get_string_size(TITLE,HORIZONTAL_ALIGNMENT_LEFT,-1,24)
 results.get_string_size(TITLE,HORIZONTAL_ALIGNMENT_LEFT,-1,32)
 results.clear_cache()
 check(font.get_string_size(TITLE,HORIZONTAL_ALIGNMENT_LEFT,-1,24).is_equal_approx(metrics),"result cache changes cannot alter UI title metrics")
 for control in bridge.song_title_fonts.bound_controls:
  var key := "normal_font" if control is RichTextLabel else "font"
  check(no_system(control.get_theme_font(key)),"all fallback chains local: "+str(control.name))
  check(control.get_theme_font(key).has_char("龍".unicode_at(0)),"target Chinese coverage: "+str(control.name))
 var info=game.menu._all_songs[0]
 info.song_name=TITLE
 game.menu.refresh_playlist();game.menu._select_song(0)
 check(game.menu.songs_menu.get_item_text(0).contains(TITLE),"local list real title")
 check(game.menu.get_node("SongInfo_Label").text.contains(TITLE),"local detail real title")
 var cat=bridge.catalog_panel
 cat.allow_music_requests=false
 var song=load("res://game/ui/BeatSaverPanel/BeatSaverPanel.gd").BeatSaverSongInfo.new({"name":TITLE,"description":"Self-authored metadata fixture","metadata":{"songName":TITLE,"songAuthorName":"测试作者","levelAuthorName":"谱师","duration":60},"versions":[{"diffs":[{"difficulty":"Easy"}],"previewURL":""}]})
 cat.song_data.clear();cat.song_data.append(song);cat.item_list.clear();cat.item_list.add_item(TITLE)
 cat._on_ItemList_item_selected(0)
 check(cat.get_node("song_data").text.contains(TITLE),"online details uses real metadata path, preview disabled")
 bridge.open_catalog_sources();await frames();check(not bridge.hint.visible,"online bottom hint hidden")
 game.show_MapSourceDialogs(false)
 await game.start_map(info,info.difficulty_beatmaps[0]);await frames(8)
 check(not bridge.hint.visible,"playing bottom hint hidden")
 check(game.point_label.visible and game.multiplier_label.visible and game.percent_indicator.visible,"original score, combo and accuracy preserved")
 check(not bridge.feedback.visible,"gameplay has no added feedback banner")
 game._transition_game_state(game.gamestate_paused);await frames()
 check(bridge.hint.visible,"actual song pause shows hint")
 check(game.pause_menu.ui_control.get_node("Label").text.contains(TITLE),"pause title actual metadata")
 game._unpause_button();await frames(210);check(not bridge.hint.visible,"resume hides hint")
 game._transition_game_state(game.gamestate_paused);await frames();game._restart_button();await frames(10)
 check(not bridge.hint.visible,"retry hides hint")
 game._on_song_ended();await frames(4)
 check(not bridge.hint.visible,"result hides hint")
 var title_mesh: TextMesh=game.endscore.get_node("NameLabel").mesh
 check(title_mesh.text.contains(TITLE),"result title actual metadata")
 check(no_system(title_mesh.font) and title_mesh.font.has_char("龍".unicode_at(0)),"result TextMesh local CJK font")
 game._main_menu_button();await frames();check(not bridge.hint.visible,"return menu hint hidden")
 check(bridge.control_mode == "dynamic","default dynamic control retained")
 game._transition_game_state(game.gamestate_settings);await frames();check(not bridge.hint.visible,"settings hint hidden")
 check(not game.point_label.visible and not game.multiplier_label.visible and not game.percent_indicator.visible,"settings hide original gameplay statistics")
 game._main_menu_button();await frames()
 var map_script=load("res://game/Map.gd")
 var saved_info=map_script.current_info
 map_script.current_info=null
 game.gamestate=game.gamestate_paused
 bridge._update_hint_visibility();check(not bridge.hint.visible,"paused state without loaded song does not show hint")
 game.gamestate=game.gamestate_mapselection;map_script.current_info=saved_info
 bridge._update_hint_visibility()
 print("TITLE_UI_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"font_data_bytes":font.data.size(),"covered_characters":font.get_supported_chars().length(),"bound_controls":bridge.song_title_fonts.bound_controls.size(),"system_fallback":font.allow_system_fallback,"no_network_music":true}))
 bridge.request_exit()
