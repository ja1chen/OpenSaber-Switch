#!/usr/bin/env python3
"""Compose from pinned Open Saber, with small reviewed compatibility patches.
Never edit the generated project or upstream tree. Original game logic stays upstream.
"""
import pathlib,shutil,re,json,hashlib,sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
UP=ROOT/'upstream/BeepSaber-64200ad3572b634ae57159e234e87b5e3e5d96eb'
REV=ROOT/'baseline-rev3'
GAME_VERSION='0.3.48-intro3'
assert 0 < len(GAME_VERSION.encode('utf-8')) < 16, 'Game version must fit the Switch NACP version field'
if not REV.exists(): REV=ROOT.parent/'switch-recovery/Open-Saber-Switch-0.2.0-rev3-source'
OUT=ROOT/(sys.argv[1] if len(sys.argv)>1 else 'project')
assert not OUT.exists(), 'Use a new generated project directory; do not overwrite work.'
EXCLUDE=('addons/','android/','bin/','doc/','game/data/maps/','game/scripts/SongUploader/','game/scripts/webxr/','game/ui/BeatSageUI/','game/ui/YouTubeUI/','OQ_Toolkit/OQ_ARVROrigin/','game/scripts/HighscoreTable/HighscoreTableTest.gd','game/scripts/HighscoreTable/HighscoreTableTest.tscn','openxr_action_map.tres')
EXT={'.gd','.godot','.tscn','.tres','.material','.theme','.phymat','.obj','.mtl','.gdshader','.png','.jpg','.svg','.glb','.ogg','.wav','.ttf','.otf','.json','.dat'}
for p in UP.rglob('*'):
 rel=p.relative_to(UP).as_posix()
 if not p.is_file() or rel.startswith(EXCLUDE) or p.name.startswith('.') or 'HTTPRequestPool' in rel or rel=='export_presets.cfg': continue
 if p.suffix not in EXT and p.name!='LICENSE':continue
 q=OUT/rel;q.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,q)
# The isolated Godot 3 material retains the pre-rename texture spelling.
# Preserve that original material by supplying the same upstream emission image
# at its legacy path, rather than replacing any active scene or artwork.
shutil.copy2(OUT/'game/BeepCube/BeepCubeEmission.png', OUT/'game/data/BeepCube_Emission.png')
changes={}
def edit(path,fn):
 p=OUT/path; old=p.read_text();new=fn(old)
 if old!=new:p.write_text(new);changes[str(path)]=hashlib.sha256(new.encode()).hexdigest()
def func(s,name,body):
 lines=s.splitlines(keepends=True);start=next(i for i,l in enumerate(lines) if re.match(r'func '+re.escape(name)+r'\(',l))
 end=start+1
 while end<len(lines):
  l=lines[end]
  if l.strip() and not l[0].isspace() and not l.startswith('#'):break
  end+=1
 return ''.join(lines[:start])+body.rstrip()+'\n\n'+''.join(lines[end:])
def sub(s,a,b):
 assert a in s,a[:110]
 return s.replace(a,b)
# Keep all original application/autoload/audio/shader globals, not the plugin/server.
def config(s):
 s=s.replace('config/name="Open Saber"','config/name="Open Saber Switch"\nconfig/use_custom_user_dir=true\nconfig/custom_user_dir_name="GodotNXProbe"')
 s=s.replace('config/name="Open Saber Switch"',f'config/name="Open Saber Switch"\nconfig/version="{GAME_VERSION}"')
 s=s.replace('res://addons/stopwatch/public/StopwatchFactory.gd','res://switch_adapter/local_stopwatch.gd')
 s=s.replace('window/size/viewport_width=960','window/size/viewport_width=1280').replace('window/size/viewport_height=540','window/size/viewport_height=720')
 s=s.replace('[display]','[display]\nwindow/stretch/mode="canvas_items"\nwindow/stretch/aspect="keep"')
 s=re.sub(r'\[editor_plugins\].*?(?=\[)', '[editor_plugins]\nenabled=PackedStringArray()\n\n',s,flags=re.S)
 s=re.sub(r'\[gdnative\].*?(?=\[)', '',s,flags=re.S)
 s=re.sub(r'^renderer/rendering_method(?:\.mobile)?=.*\n?', '', s, flags=re.M)
 s=s.replace('[rendering]','[rendering]\nrenderer/rendering_method="gl_compatibility"\nrenderer/rendering_method.mobile="gl_compatibility"\nrenderer/rendering_method.nx="gl_compatibility"')
 s=s.replace('[importer_defaults]','[importer_defaults]\nwav={"compress/mode": 0}\n')
 s=s.replace('openxr/enabled=true','openxr/enabled=false')
 s=s.replace('window/subwindows/embed_subwindows=false','window/subwindows/embed_subwindows=true')
 return s+'\n[physics]\n3d/physics_engine="GodotPhysics3D"\n'
edit('project.godot',config)
edit('game/data/background/endpath.obj',lambda s:s.replace('endpath.mtl.mtl','endpath.mtl'))
# Remove excluded network integrations and replace the old 3D splash with the startup overlay.
def main_scene(s):
 blocks=re.split(r'\n(?=\[)',s);keep=[]
 for b in blocks:
  h=b.splitlines()[0]
  if h.startswith('[ext_resource') and (any(x in h for x in EXCLUDE) or 'res://game/GodotSplash.tscn' in h):continue
  if h.startswith('[node'):
   name=re.search(r'name="([^"]+)"',h).group(1); m=re.search(r'parent="([^"]+)"',h);parent=m.group(1) if m else ''
   path=(parent+'/' if parent!='.' else '')+name
   if name in ['SongUploader','GodotSplash'] or name in ['BeatSage_Canvas','YouTube_Canvas'] or parent.startswith(('MapSourceDialogs/BeatSage_Canvas','MapSourceDialogs/YouTube_Canvas')):continue
  if h.startswith('[connection') and any(x in h for x in ['SongUploader','BeatSage','YouTube']):continue
  b=b.replace(', "song_uploader_ref"','').replace(', "beat_sage_panel"','');b=re.sub(r'^beat_sage_panel = .*\n?','',b,flags=re.M);b=re.sub(r'^song_uploader_ref = .*\n?','',b,flags=re.M)
  keep.append(b)
 s='\n'.join(keep)
 firstnode=min(s.index('[node'),s.index('[sub_resource'))
 s=s[:firstnode]+'[ext_resource type="Script" path="res://switch_adapter/original_bridge.gd" id="99_switch"]\n\n'+s[firstnode:]
 idx=s.find('\n[connection')
 node='\n[node name="SwitchAdapter" type="Node" parent="."]\nscript = ExtResource("99_switch")\n'
 return s[:idx]+node+s[idx:] if idx>=0 else s+node
edit('game/BeepSaber_Game.tscn',main_scene)
def main(s):
 s=s.replace('var version := "0.5.0"',f'var version := "Switch {GAME_VERSION}"\nvar _unpause_in_progress := false')
 s=re.sub(r'^@onready var (cube_template).*\n','',s,flags=re.M)
 s=s.replace('\tif not vr.inVR:\n\t\txr_origin.add_child(preload("res://OQ_Toolkit/OQ_ARVROrigin/Feature_VRSimulator.tscn").instantiate())\n','')
 s=s.replace('.presize(100)', '.presize(16)',1).replace('.presize(100)', '.presize(8)',1)
 s=sub(s,'var _in_wall := false','var _in_wall := false\nvar _startup_intro = preload("res://switch_adapter/startup_intro.gd").new()\nvar _map_start_in_progress := false\nvar _render_preparation = preload("res://switch_adapter/render_preparation.gd").new()')
 s=sub(s,'func _ready() -> void:\n','func _ready() -> void:\n\t_startup_intro.name = "StartupIntro"\n\tadd_child(_startup_intro)\n\tadd_child(_render_preparation)\n\t$pre_renderer.process_mode = Node.PROCESS_MODE_DISABLED\n')
 s=sub(s,'func start_map(info: MapInfo, map_difficulty: DifficultyInfo) -> void:\n','''func start_map(info: MapInfo, map_difficulty: DifficultyInfo) -> void:
	if Engine.has_singleton("NXMotion") and not get_node("SwitchAdapter").can_start(): return
	if _map_start_in_progress: return
	_map_start_in_progress = true
	menu.song_preview.stop()
	if not await _render_preparation.begin(self):
		_render_preparation.finish(false)
		_map_start_in_progress = false
		return
	var map_started := Time.get_ticks_usec()
''')
 s=sub(s,'\t\tvr.log_error("Could not read map data from " + map_filename)','\t\tvr.log_error("Could not read map data from " + map_filename)\n\t\t_render_preparation.finish(false)\n\t\t_map_start_in_progress = false\n\t\treturn')
 s=sub(s,'\tif not Map.load_beatmap(info, map_difficulty, map_data):\n\t\treturn','\tif not Map.load_beatmap(info, map_difficulty, map_data):\n\t\t_render_preparation.finish(false)\n\t\t_render_preparation.show_load_error(Map.last_load_error if not Map.last_load_error.is_empty() else "Unsupported beatmap.")\n\t\t_map_start_in_progress = false\n\t\treturn\n\t_render_preparation.record_stage("map_load", map_started)')
 s=s.replace('AudioStreamOggVorbis.load_from_file(info.filepath + info.song_filename)','preload("res://switch_adapter/audio_loader.gd").load_song(info.filepath + info.song_filename)')
 s=sub(s,'''\tif Map.event_stack.is_empty():
\t\tevent_driver.set_all_on(Map.color_left, Map.color_right)
\telse:
\t\tevent_driver.set_all_off()''', '\tvar stage_report := preload("res://switch_adapter/stage_lighting.gd").initialize(event_driver, Map.event_stack, Map.color_left, Map.color_right)\n\tprint("STAGE_LIGHTING ", JSON.stringify(stage_report))')
 s=sub(s,'\tsong_player.stream = preload("res://switch_adapter/audio_loader.gd")','\tvar audio_started := Time.get_ticks_usec()\n\tsong_player.stream = preload("res://switch_adapter/audio_loader.gd")')
 s=sub(s,'\t_audio_synced_after_restart = false\n','\t_render_preparation.record_stage("audio_load", audio_started)\n\tif song_player.stream == null:\n\t\t_render_preparation.finish(false)\n\t\t_map_start_in_progress = false\n\t\treturn\n\tif Engine.has_singleton("NXMotion") and not get_node("SwitchAdapter").can_start():\n\t\t_render_preparation.finish(false)\n\t\t_map_start_in_progress = false\n\t\treturn\n\t_render_preparation.finish(true)\n\t_map_start_in_progress = false\n\t_audio_synced_after_restart = false\n')
 s=sub(s,'func _restart_button() -> void:\n\tstart_map(Map.current_info, Map.current_difficulty)\n\tendscore.visible = false\n\tpause_menu.visible = false', 'func _restart_button() -> void:\n\tif Engine.has_singleton("NXMotion") and not get_node("SwitchAdapter").can_start(): return\n\tstart_map(Map.current_info, Map.current_difficulty)')
 s=func(s,'_on_ScenePool_new_scene_instanced','''func _on_ScenePool_new_scene_instanced(obj: Node3D, during_presizing: bool) -> void:
	track.add_child(obj)
	if during_presizing:
		if obj is BeepCube or obj is ChainLink: obj.hide_cube()
		else: obj.visible = false
''')
 s=sub(s,'''\t#render common assets for a couple of frames to prevent performance issues when loading them mid game
\t($pre_renderer as Node3D).visible = true
\tawait get_tree().process_frame
\tawait get_tree().process_frame
\tawait get_tree().process_frame
\t($pre_renderer as Node3D).queue_free()''','\t# Real draw completion is handled before the first song by RenderPreparation.')
 s=s.replace('\t_audio_synced_after_restart = false\n','\t_audio_synced_after_restart = false\n\tsong_player.stream_paused = false\n')
 s=func(s,'recenter','func recenter() -> void:\n\tpass # Fixed TV camera; per-hand neutral belongs to the Switch bridge.')
 s=re.sub(r'\t# to allow extending/sheething.*?\t# check for saber rumble','\t# check for saber rumble',s,flags=re.S)
 s=s.replace('var current_percent := Scoreboard.right_notes/(Scoreboard.right_notes+Scoreboard.wrong_notes)','var current_percent := Scoreboard.right_notes / maxf(1.0, Scoreboard.right_notes + Scoreboard.wrong_notes)')
 s=s.replace('if showing:', 'if showing and map_source_dialogs.get_child_count() > 0:')
 s=s.replace('func _main_menu_button() -> void:\n','func _main_menu_button() -> void:\n\tsong_player.stop()\n\tsong_player.stream_paused = false\n')
 s=s.replace('func _unpause_button() -> void:\n','func _unpause_button() -> void:\n\tif _unpause_in_progress or gamestate != gamestate_paused: return\n\t_unpause_in_progress = true\n')
 s=s.replace('\tsong_player.play(pause_position)','\t_unpause_in_progress = false\n\tif gamestate != gamestate_paused: return\n\tsong_player.stream_paused = false')
 s+='\nfunc _exit_tree() -> void:\n\tfor state in [gamestate_bootup, gamestate_mapcomplete, gamestate_mapselection, gamestate_newhighscore, gamestate_paused, gamestate_playing, gamestate_settings]:\n\t\tstate.free()\n'
 return s
edit('game/BeepSaber_Game.gd',main)
edit('game/BeepSaber_Game.gd',lambda s:sub(sub(s,'var _audio_synced_after_restart := false','var _audio_synced_after_restart := false\nvar _audio_restart_requested_msec := 0'),'\tsong_player.play(0.0)','\t_audio_restart_requested_msec = Time.get_ticks_msec()\n\tsong_player.play(0.0)'))
def arc_materials(s):
 s=sub(s,'class_name Arc','class_name Arc\n\nconst SwitchResourceGuard = preload("res://switch_adapter/resource_guard.gd")')
 s=sub(s,'load("res://game/Arc/Arc.material").duplicate() as ShaderMaterial','SwitchResourceGuard.load_shader_material("res://game/Arc/Arc.material", ["FastNoiseLite", "NoiseTexture2D"])')
 s=sub(s,'static var right_material := left_material.duplicate() as ShaderMaterial','static var right_material := SwitchResourceGuard.clone_shader_material(left_material, "Arc.right")')
 s=sub(s,'static var left_material_magnet := left_material.duplicate() as ShaderMaterial','static var left_material_magnet := SwitchResourceGuard.clone_shader_material(left_material, "Arc.left_magnet")')
 s=sub(s,'static var right_material_magnet := right_material.duplicate() as ShaderMaterial','static var right_material_magnet := SwitchResourceGuard.clone_shader_material(right_material, "Arc.right_magnet")')
 return s
edit('game/Arc/Arc.gd',arc_materials)
# In an RD-disabled native build the method is absent, not a callable returning
# null. Dynamic capability probing keeps the original OpenGL lighting branch.
edit('game/event_driver.gd',lambda s:sub(s,'\tif not RenderingServer.get_rendering_device():','\tvar rendering_device: Object = null\n\tif RenderingServer.has_method(&"get_rendering_device"):\n\t\trendering_device = RenderingServer.call(&"get_rendering_device")\n\tif rendering_device == null:'))
for p in (OUT/'game/scripts/GameState').glob('*.gd'):
 edit(p.relative_to(OUT),lambda s:s.replace('game.song_player.stop()', 'game.song_player.stream_paused = true') if p.name=='Paused.gd' else s)
edit('game/scripts/GameState/MapSelection.gd',lambda s:s.replace('game.show_MapSourceDialogs(true)','game.show_MapSourceDialogs(false)'))
edit('game/scripts/GameState/NewHighscore.gd',lambda s:func(s,'_ready','''func _ready(game: BeepSaber_Game) -> void:
	# TV results do not use the original VR name buttons or custom keyboard.
	# Preserve the record through the existing local save path, then show results.
	game._submit_highscore("Switch Player")
'''))
# In VR these are separate physical panels. On TV the source chooser would
# cover the settings page, so it is opened explicitly by Online songs only.
edit('game/scripts/GameState/Settings.gd',lambda s:sub(s,'game.show_MapSourceDialogs(true)','game.show_MapSourceDialogs(false)'))
edit('game/scripts/GameState/Playing.gd',lambda s:s.replace('\tif game.left_controller.by_just_pressed():\n\t\tgame._transition_game_state(game.gamestate_paused)\n',''))
edit('game/scripts/GameState/Playing.gd',lambda s:sub(s,'if game.song_player.get_playback_position() < 0.5:', 'if preload("res://switch_adapter/audio_restart_gate.gd").ready(game.song_player.get_playback_position(), Time.get_ticks_msec() - game._audio_restart_requested_msec):'))
# Skip before instantiation so hidden center walls have no mesh or collision area.
edit('game/scripts/GameState/Playing.gd',lambda s:sub(s,'''\t\tvar wall := wall_template.instantiate() as Wall
\t\twall.spawn(Map.obstacle_stack.pop_back() as ObstacleInfo, current_beat)''','''\t\tvar obstacle := Map.obstacle_stack.pop_back() as ObstacleInfo
\t\tif Settings.hide_center_walls and obstacle.overlaps_center_lanes(): continue
\t\tvar wall := wall_template.instantiate() as Wall
\t\twall.spawn(obstacle, current_beat)'''))
edit('game/BeatmapInfo/ObstacleInfo.gd',lambda s:s+'''
# Four lanes occupy [0,4). Keep walls entirely outside the middle two lanes.
# Include overhead walls: the fixed TV player cannot crouch either.
func overlaps_center_lanes() -> bool:
\treturn width > 0 and line_index < 3 and line_index + width > 1
''')
edit('OQ_Toolkit/vr_autoload.gd',lambda s:func(s,'initialize','''func initialize(origin: XROrigin3D, camera: XRCamera3D, left_hand: BeepSaberController, right_hand: BeepSaberController, _render_scale: float = 1.0) -> void:
	_init_vr_log()
	vrOrigin = origin
	vrCamera = camera
	leftController = left_hand
	rightController = right_hand
	inVR = false'''))
# Retain original menu, discovery/metadata, sort, difficulty, settings, records.
def menu(s):
 s=sub(s,'var song_preview_transition_time := 1.0','var song_preview_transition_time := 1.0\nvar _startup_preview_ready := false')
 s=sub(s,'func _ready() -> void:\n','func _ready() -> void:\n\tcall_deferred("_enable_preview_after_startup")\n')
 s=re.sub(r'^@export var song_uploader_ref.*\n','',s,flags=re.M)
 s=s.replace('preload("res://game/scripts/BackgroundImgLoader.gd")','preload("res://switch_adapter/cover_loader.gd")')
 start=s.index('\t#copy sample songs');end=s.index('\tvar songs_with_modify_times',start)
 s=s[:start]+'\t_all_songs.clear()\n\t_discover_all_songs("res://songs/")\n\t_discover_all_songs(Constants.APPDATA_PATH + "Songs/")\n'+s[end:]
 s=s.replace('func _discover_all_songs(seek_path: String) -> void:\n\t_all_songs.clear()','func _discover_all_songs(seek_path: String) -> void:')
 s=sub(s,'func _set_cur_playlist(songs: Array[MapInfo]) -> void:\n', 'func _set_cur_playlist(songs: Array[MapInfo]) -> void:\n\t_bg_img_loader.clear_pending()\n')
 s=sub(s,'cover.call_deferred("set_texture", img_tex)', 'cover.texture = img_tex')
 s=sub(s,'songs_menu.call_deferred("set_item_icon", list_idx,img_tex)', 'if list_idx >= 0 and list_idx < songs_menu.item_count: songs_menu.set_item_icon(list_idx,img_tex)')
 s=s.replace('\tif current_id.size() > 0:', '\tif song_count == 0: return\n\tif current_id.size() == 0: current_id = PackedInt32Array([0])\n\tif current_id.size() > 0:')
 s=s.replace('\tcurrent_selected = id','\tif id < 0 or id >= _currently_selected_songlist_ref.size(): return\n\tcurrent_selected = id\n\tsongs_menu.select(id)',1)
 s=s.replace('\tvar map := _currently_selected_songlist_ref[id]','\tvar map := _currently_selected_songlist_ref[id]\n\tdelete_button.text = "Delete"\n\tdelete_button.disabled = map.filepath.begins_with("res://")',1)
 s=s.replace('func _on_Delete_Button_button_up() -> void:\n','func _on_Delete_Button_button_up() -> void:\n\tif current_selected < 0 or current_selected >= _currently_selected_songlist_ref.size(): return\n\tif _currently_selected_songlist_ref[current_selected].filepath.begins_with("res://"): return\n')
 s=s.replace('func _delete_map(map: MapInfo) -> void:\n','func _delete_map(map: MapInfo) -> void:\n\tif map == null or not map.filepath.begins_with(Constants.APPDATA_PATH + "Songs/"): return\n')
 start=s.index('\tplay_preview(FileAccess.');end=s.index('\n\tdiff_menu.clear()',start)
 s=s[:start]+'\t_play_selected_song_preview()\n'+s[end:]
 s=sub(s,"func play_preview(buffer: PackedByteArray, start_time: float = 0.0, duration: float = -1.0, buffer_data_type_hint: String = 'ogg') -> void:\n", "func play_preview(buffer: PackedByteArray, start_time: float = 0.0, duration: float = -1.0, buffer_data_type_hint: String = 'ogg') -> void:\n\tif not _startup_preview_ready: return\n")
 s+='''
func _preview_menu_visible() -> bool:
	if not beepsaber_game.is_node_ready(): return false
	var bridge := beepsaber_game.get_node("SwitchAdapter")
	return beepsaber_game._startup_intro.finished and bridge.initialized and is_visible_in_tree() and beepsaber_game.main_menu.is_visible_in_tree() and beepsaber_game.gamestate == beepsaber_game.gamestate_mapselection and not beepsaber_game._map_start_in_progress and not beepsaber_game.map_source_dialogs.visible and not bridge.lan_panel.visible

func _enable_preview_after_startup() -> void:
	# Child menu ready/playlist selection precedes the parent's TV setup and
	# the splash fade. Wait for a completed menu draw, not an elapsed timeout.
	while not _startup_preview_ready:
		while not _preview_menu_visible(): await get_tree().process_frame
		if DisplayServer.get_name() == "headless": await get_tree().process_frame
		else: await RenderingServer.frame_post_draw
		await get_tree().process_frame
		if not _preview_menu_visible(): continue
		_startup_preview_ready = true
		_play_selected_song_preview()

func _play_selected_song_preview() -> void:
	song_preview.stop()
	($song_prev/stop_prev as Timer).stop()
	if not _startup_preview_ready or not _preview_menu_visible(): return
	if current_selected < 0 or current_selected >= _currently_selected_songlist_ref.size(): return
	if main_song_player_ref.playing: return
	# Use the current selection; an earlier startup selection may be stale.
	var map := _currently_selected_songlist_ref[current_selected]
	song_preview.stream = preload("res://switch_adapter/audio_loader.gd").load_song(map.filepath + map.song_filename)
	if song_preview.stream:
		song_preview.volume_db = -12.0
		song_preview.play(map.preview_start_time)
		($song_prev/stop_prev as Timer).start(maxf(0.1, map.preview_duration))
'''
 s=func(s,'_on_stop_prev_timeout','func _on_stop_prev_timeout() -> void:\n\tsong_preview.stop()')
 s=s.replace('\tawait keyboard.ready','\t_bg_img_loader.set_intro_paused(true)\n\tadd_child(_bg_img_loader)\n\tif not keyboard.is_node_ready(): await keyboard.ready')
 s=re.sub(r'\tif song_uploader_ref.*?\n\t\$version', '\t$upload_url.text = "Local songs + online catalog"\n\t$version',s,flags=re.S)
 s=s.replace('\tget_tree().quit()', '\tget_tree().call_group("switch_feedback", "request_exit")')
 s=s.replace('func _text_input_enter(_text: String)', 'func _text_input_enter(_text: String = "")')
 s=s.replace('\tkeyboard._text_edit.focus_exited.connect(_text_input_enter)\n','')
 for name in ['_text_input_enter','_text_input_cancel','_text_input_changed']:
  marker=next(line for line in s.splitlines() if line.startswith('func '+name+'('))
  s=s.replace(marker,marker+'\n\tif beepsaber_game.gamestate != beepsaber_game.gamestate_mapselection: return')
 s=s.replace('\tkeyboard.visible=true\n\tkeyboard._text_edit.grab_focus()', '\tkeyboard._text_edit.text = ""\n\tkeyboard.visible=true\n\tget_tree().call_group("switch_feedback", "focus_keyboard", false)')

 s=s.replace('\tsong_preview.stop()\n\t_load_map_and_start','\tif _currently_selected_songlist_ref.is_empty(): return\n\tif Engine.has_singleton("NXMotion") and not get_tree().get_first_node_in_group("switch_feedback").can_start(): return\n\tsong_preview.stop()\n\t_load_map_and_start')
 return s
edit('game/BeepSaberMainMenu.gd',menu)

def external_preview(s):
 s=sub(s,'var _startup_preview_ready := false','var _startup_preview_ready := false\nvar _preview_worker := preload("res://switch_adapter/song_preview.gd").new()')
 s=sub(s,'\tcall_deferred("_enable_preview_after_startup")','\tadd_child(_preview_worker)\n\t_preview_worker.configure(self)\n\tcall_deferred("_enable_preview_after_startup")')
 s=sub(s,'func _play_selected_song_preview() -> void:\n','func _play_selected_song_preview() -> void:\n\t_preview_worker.cancel()\n')
 s=sub(s,'\tsong_preview.stream = preload("res://switch_adapter/audio_loader.gd").load_song(map.filepath + map.song_filename)', '\tif not map.filepath.begins_with("res://"):\n\t\t_preview_worker.request(map.filepath + map.song_filename, map.preview_start_time, map.preview_duration)\n\t\treturn\n\tsong_preview.stream = preload("res://switch_adapter/audio_loader.gd").load_song(map.filepath + map.song_filename)')
 return s
edit('game/BeepSaberMainMenu.gd',external_preview)

# Last-play metadata is additive to the legacy per-difficulty count records.
def recent_play_history(s):
 s=sub(s,'\tfor count in key_dict.values():\n\t\ttotal += count','\tfor rank in key_dict:\n\t\tif str(rank).is_valid_int(): total += int(key_dict[rank])')
 s += """
# Record accepted starts, including songs later abandoned; completion counts stay unchanged.
func mark_played(map_info: MapInfo) -> void:
\tvar song_key := map_info.get_key()
\tvar entry := Utils.get_dict(_pc_table, song_key, {})
\t_pc_table[song_key] = entry
\tentry["_last_played"] = Time.get_unix_time_from_system()
\tsave_table()

func get_last_played(map_info: MapInfo) -> float:
\tvar entry := Utils.get_dict(_pc_table, map_info.get_key(), {})
\tvar value: Variant = entry.get("_last_played", 0.0)
\tif (value is float or value is int) and is_finite(float(value)):
\t\treturn maxf(0.0, float(value))
\treturn 0.0
"""
 return s
edit('game/scripts/PlayCountTable.gd',recent_play_history)
edit('game/BeepSaber_Game.gd',lambda s:sub(s,'\tsong_player.play(0.0)','\tsong_player.play(0.0)\n\tPlayCount.mark_played(info)'))
def recent_play_menu(s):
 s=sub(s,'\tMostPlayed\n','\tMostPlayed,\n\tRecentlyPlayed\n')
 s=sub(s,'\tplaylist_selector.add_item("Most Played")','\tplaylist_selector.add_item("Most Played")\n\tplaylist_selector.add_item("Recently Played")')
 s=sub(s,'\t\tPlaylistOptions.AllSongs:',"""\t\tPlaylistOptions.RecentlyPlayed:
\t\t\tvar recent: Array[MapInfo] = _all_songs.duplicate()
\t\t\t# Stable sort leaves ties/never-played songs in normal library order.
\t\t\tvar indexed: Array = []
\t\t\tfor i in recent.size():
\t\t\t\tindexed.append({"song": recent[i], "time": PlayCount.get_last_played(recent[i]), "index": i})
\t\t\tindexed.sort_custom(func(a, b): return a.time > b.time if a.time != b.time else a.index < b.index)
\t\t\tfor i in indexed.size(): recent[i] = indexed[i].song
\t\t\t_set_cur_playlist(recent)
\t\tPlaylistOptions.AllSongs:""")
 return s
edit('game/BeepSaberMainMenu.gd',recent_play_menu)
edit('game/scripts/GameState/MapSelection.gd',lambda s:sub(s,'\tgame.main_menu._show()','\tgame.main_menu._show()\n\tif game.menu.is_node_ready() and game.menu.playlist_selector.get_selected_id() == game.menu.PlaylistOptions.RecentlyPlayed:\n\t\tgame.menu.refresh_playlist()'))

edit('game/BeepSaberMainMenu.gd',lambda s:sub(s,'func _discover_all_songs(seek_path: String) -> void:\n','func _discover_all_songs(seek_path: String) -> void:\n\tvar before := _all_songs.size()\n') .replace('\nfunc _set_cur_playlist(songs:', '\n\tprint("SONG_LIBRARY ", JSON.stringify({"source":seek_path,"accepted":_all_songs.size()-before,"total":_all_songs.size()}))\n\nfunc _set_cur_playlist(songs:'))

# ConfigFile.load merges into a reused object; clear before loading saved state.
edit('game/Settings.gd',lambda s:s.replace('\tvar config_error := config.load(CONFIG_PATH)','\tconfig.clear()\n\tvar config_error := config.load(CONFIG_PATH)'))
def center_wall_settings(s):
 s=sub(s,'var events: bool:', '''var hide_center_walls: bool:
\tset(value):
\t\thide_center_walls = value
\t\tset_and_emit(&"hide_center_walls", value)
var events: bool:''')
 s=sub(s,'\tbombs_enabled = true,','\tbombs_enabled = true,\n\thide_center_walls = true,')
 s=sub(s,'\tbombs_enabled = Utils.get_bool(settings_dict, "bombs_enabled", true)','\tbombs_enabled = Utils.get_bool(settings_dict, "bombs_enabled", true)\n\thide_center_walls = Utils.get_bool(settings_dict, "hide_center_walls", true)')
 return s
edit('game/Settings.gd',center_wall_settings)
def center_wall_panel(s):
 s=sub(s,'@onready var bombs_enabled_control :=', '@onready var hide_center_walls_control := $ScrollContainer/VBox/hide_center_walls as CheckButton\n@onready var bombs_enabled_control :=')
 s=sub(s,'\tbombs_enabled_control.button_pressed = Settings.bombs_enabled','\tbombs_enabled_control.button_pressed = Settings.bombs_enabled\n\thide_center_walls_control.set_pressed_no_signal(Settings.hide_center_walls)')
 s=func(s,'_restore_defaults','''func _restore_defaults() -> void:
\t# Keep defaults pending like other edits; Apply saves, B/L/R can discard.
\tfor key in Settings.default_values:
\t\tSettings.set(key, Settings.default_values[key])
\tset_controls_from_settings()
''')
 return s+'''
func _on_hide_center_walls_toggled(button_pressed: bool) -> void:
\tSettings.hide_center_walls = button_pressed
'''
edit('game/settings_Panel.gd',center_wall_panel)
def center_wall_panel_scene(s):
 s=sub(s,'[node name="SaberThicknessRow"', '''[node name="hide_center_walls" type="CheckButton" parent="ScrollContainer/VBox"]
layout_mode = 2
tooltip_text = "Hide walls in the middle two lanes, including overhead walls. Keep side walls."
theme = SubResource("3")
text = "Hide Center Walls:"

[node name="SaberThicknessRow"''')
 return s+'\n[connection signal="toggled" from="ScrollContainer/VBox/hide_center_walls" to="." method="_on_hide_center_walls_toggled"]\n'
edit('game/settings_Panel.tscn',center_wall_panel_scene)
# VR keys relied on TextEdit retaining focus. A controller must focus the keys,
# so direct only their generated text edits to the original TextEdit instance.
def virtual_keyboard(s):
 s=s.replace('class_name VirtualKeyboard','class_name VirtualKeyboard\nvar switch_text_target: TextEdit')
 s=s.replace('\tInput.parse_input_event(ev)', '\tif is_instance_valid(switch_text_target):\n\t\tif ev.pressed:\n\t\t\tif ev.keycode == KEY_BACKSPACE: switch_text_target.backspace()\n\t\t\telif ev.unicode > 0: switch_text_target.insert_text_at_caret(String.chr(ev.unicode))\n\t\treturn\n\tInput.parse_input_event(ev)')
 return s
edit('OQ_Toolkit/OQ_UI2D/controls/VirtualKeyboard.gd',virtual_keyboard)
# Both upstream keyboard roots are created hidden, yet their _ready() grabbed
# TextEdit focus. NX synchronously opens its system applet on that focus, before
# the deferred TV bridge can hide/reparent controls. Keep the original in-game
# keyboard and disable only its duplicate native popup before child ready.
def controller_keyboard(s):
 s=sub(s,'func _ready() -> void:', 'func _enter_tree() -> void:\n\tvar field := get_node("OQ_UI2DCanvas_TextInput/TextEdit") as TextEdit\n\tfield.virtual_keyboard_enabled = false\n\nfunc _ready() -> void:')
 assert s.count('\t_text_edit.grab_focus()\n') == 2
 s=s.replace('\t_text_edit.grab_focus()\n','')
 return s
edit('OQ_Toolkit/OQ_UI2D/scripts/OQ_UI2DKeyboard.gd',controller_keyboard)


edit('game/scripts/BeepSaberController.gd',lambda s:func(func(s,'_physics_process','func _physics_process(_dt: float) -> void:\n\treset_movement_aabb()'),'simple_rumble','func simple_rumble(_intensity: float, _duration: float) -> void:\n\tpass # Per-side haptics require a native API; do not send XR calls.'))
edit('game/SpectatorWindow.gd',lambda s:func(func(s,'_ready','func _ready() -> void:\n\tvisible = false'),'on_settings_changed','func on_settings_changed(_key: StringName) -> void:\n\tvisible = false'))
# Guard real swing continuity, speed and duplicate contacts without changing scoring.
def saber(s):
 s=s.replace('\tif Scoreboard.paused: return','\tif Scoreboard.paused or not controller.get_meta("switch_pose_valid", false): return\n\tif last_dt <= 0.0 or (saber_end - saber_end_past).length() / last_dt < 0.20: return')
 s=s.replace('\tvar note := cut_object as Cuttable','\tvar note := cut_object as Cuttable\n\tif note is BeepCube and not note.mi.visible: return')
 s=s.replace('\tnote.cut(type, controller_speed, cutplane, controller)','\tif cutplane.normal.length_squared() < 0.5: return\n\tnote.cut(type, controller_speed, cutplane, controller)')
 return s
edit('game/LightSaber.gd',saber)
# Require current controller-orientation motion; synthetic elbow easing alone
# must not become a cut. Existing tip-speed and continuity gates still apply.
edit('game/LightSaber.gd',lambda s:sub(s,
 '\tif Scoreboard.paused or not controller.get_meta("switch_pose_valid", false): return',
 '\tif Scoreboard.paused or not controller.get_meta("switch_pose_valid", false): return\n\t# A synthetic elbow/body translation is not a new controller swing. Keep\n\t# ray histories updating, but do not score a stationary orientation tail.\n\tif controller.get_meta("switch_virtual_arm", false) and not controller.get_meta("switch_input_motion", false): return'))

# Bounded timing evidence only: preserve all original gates and cut ordering.
def timing_saber(s):
 s=sub(s,'\tif Scoreboard.paused or not controller.get_meta("switch_pose_valid", false): return', '\tif Scoreboard.paused: return\n\tif not controller.get_meta("switch_pose_valid", false):\n\t\t_timing_rejection(area, "pose_invalid")\n\t\treturn')
 s=sub(s,'\tif controller.get_meta("switch_virtual_arm", false) and not controller.get_meta("switch_input_motion", false): return','\tif controller.get_meta("switch_virtual_arm", false) and not controller.get_meta("switch_input_motion", false):\n\t\t_timing_rejection(area, "input_motion_gate")\n\t\treturn')
 s=sub(s,'\tif last_dt <= 0.0 or (saber_end - saber_end_past).length() / last_dt < 0.20: return','\tif last_dt <= 0.0 or (saber_end - saber_end_past).length() / last_dt < 0.20:\n\t\t_timing_rejection(area, "tip_speed_gate")\n\t\treturn')
 s=sub(s,'\tif cutplane.normal.length_squared() < 0.5: return','\tif cutplane.normal.length_squared() < 0.5:\n\t\t_timing_rejection(area, "degenerate_cut_plane")\n\t\treturn\n\tget_tree().call_group("switch_feedback", "timing_event", "contact", note, type, "accepted")')
 return s+'\nfunc _timing_rejection(area: Area3D, reason: String) -> void:\n\tvar note := area.get_parent()\n\tif note is BeepCube and note.mi.visible:\n\t\tget_tree().call_group("switch_feedback", "timing_event", "rejected", note, type, reason)\n'
edit('game/LightSaber.gd',timing_saber)
edit('game/BeepSaber_Game.gd',lambda s:sub(s,'\tsong_player.play(0.0)','\tget_tree().call_group("switch_feedback", "timing_begin")\n\tsong_player.play(0.0)'))
edit('game/Cuttable.gd',lambda s:sub(s,'\ttransform.origin.z += speed * delta','\tvar previous_z := transform.origin.z\n\ttransform.origin.z += speed * delta\n\tif self is BeepCube and previous_z < 0.0 and transform.origin.z >= 0.0:\n\t\tget_tree().call_group("switch_feedback", "timing_event", "reference", self)'))

def cube(s):
 s=s.replace('\tScoreboard.reset_combo()','\tScoreboard.reset_combo()\n\tget_tree().call_group("switch_feedback", "cut_feedback", "MISS", 0, false)',1)
 s=s.replace('\t\tScoreboard.note_cut(', '\t\tvar before := Scoreboard.points\n\t\tScoreboard.note_cut(',1)
 s=s.replace('\t\tcutted.emit(true)','\t\tget_tree().call_group("switch_feedback", "cut_feedback", "HIT" if cut_angle_accuracy > 0.0 else "OFF-ARROW", Scoreboard.points - before, true)\n\t\tcutted.emit(true)',1)
 s=s.replace('\t\tcutted.emit(false)','\t\tget_tree().call_group("switch_feedback", "cut_feedback", "WRONG COLOR", 0, false)\n\t\tcutted.emit(false)',1)
 return s
edit('game/BeepCube/BeepCube.gd',cube)
edit('game/BeepCube/BeepCube.gd',lambda s:sub(sub(s,'\tslice_particles.reset()\n\tmi.visible = true','\tslice_particles.reset()\n\tmi.visible = true\n\tget_tree().call_group("switch_feedback", "timing_spawn", self)'), 'func on_miss() -> void:\n','func on_miss() -> void:\n\tget_tree().call_group("switch_feedback", "timing_event", "miss", self)\n'))
# Synchronize actual approach geometry and score reference using one cached
# physics clock. Walls retain the body plane; blade-cut objects use HIT_Z.
edit('game/Map.gd',lambda s:sub(s,'static var current_info: MapInfo','static var song_time_s := 0.0\nstatic var playback_clock_ready := false\nstatic var current_info: MapInfo'))
edit('game/BeepSaber_Game.gd',lambda s:sub(sub(sub(s,
 'var _map_start_in_progress := false',
 'var _map_start_in_progress := false\nvar _song_timing = preload("res://switch_adapter/song_timing.gd").new()'),
 'func _ready() -> void:\n', 'func _ready() -> void:\n\tprocess_physics_priority = -80\n'),
 '\tget_tree().call_group("switch_feedback", "timing_begin")',
 '\t_song_timing.reset()\n\tMap.song_time_s = 0.0\n\tMap.playback_clock_ready = false\n\tget_tree().call_group("switch_feedback", "timing_begin")'))
edit('game/scripts/GameState/Playing.gd',lambda s:sub(s,
 '\tvar current_beat := game.song_player.get_playback_position() * Map.current_info.beats_per_minute * 0.016666666666666667',
 '\tMap.song_time_s = game._song_timing.sample(game.song_player)\n\tMap.playback_clock_ready = true\n\tvar current_beat := Map.song_time_s * Map.current_info.beats_per_minute / 60.0'))
edit('game/Cuttable.gd',lambda s:sub(sub(sub(sub(s,
 'var speed: float','const SongTiming = preload("res://switch_adapter/song_timing.gd")\n\nfunc _init() -> void:\n\tprocess_physics_priority = -60\n\nvar speed: float'),
 '\tvar previous_z := transform.origin.z\n\ttransform.origin.z += speed * delta',
 '\tif not Map.playback_clock_ready: return\n\tvar previous_z := transform.origin.z\n\ttransform.origin.z = SongTiming.note_z(beat, Map.current_info.beats_per_minute, Map.song_time_s)'),
 'previous_z < 0.0 and transform.origin.z >= 0.0','previous_z < SongTiming.HIT_Z and transform.origin.z >= SongTiming.HIT_Z'),
 'global_transform.origin.z > Constants.MISS_Z','global_transform.origin.z > Constants.MISS_Z + SongTiming.HIT_Z').replace('global_transform.origin.z > -3.0','global_transform.origin.z > -3.0 + SongTiming.HIT_Z').replace('func _physics_process(delta: float)', 'func _physics_process(_delta: float)'))
for path,expression in [('game/BeepCube/BeepCube.gd','-(note_info.beat - current_beat) * Constants.BEAT_DISTANCE'),('game/Chain/ChainLink.gd','-(beat - current_beat) * Constants.BEAT_DISTANCE'),('game/Bomb/Bomb.gd','-distance * Constants.BEAT_DISTANCE')]:
 edit(path,lambda s,e=expression:sub(s,e,e+' + preload("res://switch_adapter/song_timing.gd").HIT_Z'))
edit('game/BeepCube/BeepCube.gd',lambda s:sub(sub(s,
 'clampf((1.0 - absf(global_transform.origin.z)) / 0.5, 0.0, 1.0)',
 'preload("res://switch_adapter/song_timing.gd").beat_accuracy(global_transform.origin.z)'),
 '\t\tScoreboard.note_cut(transform.origin, beat_accuracy, cut_angle_accuracy, cut_distance_accuracy, travel_distance_factor)',
 '\t\tScoreboard.note_cut(transform.origin, beat_accuracy, cut_angle_accuracy, cut_distance_accuracy, travel_distance_factor)\n\t\tget_tree().call_group("switch_feedback", "timing_score", self, saber_type, {"timing_points":beat_accuracy*50.0,"direction_points":cut_angle_accuracy*50.0,"center_points":cut_distance_accuracy*50.0,"base_points":roundf((beat_accuracy+cut_angle_accuracy+cut_distance_accuracy)*50.0*(1.0+travel_distance_factor)),"awarded_points":Scoreboard.points-before})'))
def sync_wall(s):
 s=sub(s,'var despawn_z: float','var beat: float\nvar half_depth: float\n\nfunc _init() -> void:\n\tprocess_physics_priority = -60\n\nvar despawn_z: float')
 s=sub(s,'\ttransform.origin.z += speed * delta','\tif not Map.playback_clock_ready or Map.current_info == null: return\n\ttransform.origin.z = preload("res://switch_adapter/song_timing.gd").body_z(beat, Map.current_info.beats_per_minute, Map.song_time_s) - half_depth')
 s=sub(s,'\tvar depth := z_size * 0.5','\tvar depth := z_size * 0.5\n\tbeat = wall_info.beat\n\thalf_depth = depth')
 return s.replace('func _physics_process(delta: float)', 'func _physics_process(_delta: float)')
edit('game/Wall/Wall.gd',sync_wall)
def sync_arc(s):
 s=sub(s,'var despawn_z: float','var despawn_z: float\nvar _spawn_time_s := 0.0')
 s=sub(s,'\tarc_info = info','\tarc_info = info\n\t_spawn_time_s = current_beat * 60.0 / Map.current_info.beats_per_minute\n\tposition.z = 0.0')
 for point in ['head_beat','tail_beat']:
  expression='-(info.'+point+' - current_beat) * Constants.BEAT_DISTANCE'
  s=sub(s,expression,expression+' + preload("res://switch_adapter/song_timing.gd").HIT_Z')
 s=sub(s,'despawn_z = Constants.MISS_Z - tail_pos.z','despawn_z = Constants.MISS_Z + preload("res://switch_adapter/song_timing.gd").HIT_Z - tail_pos.z')
 s=sub(s,'\ttransform.origin.z += speed * delta','\tif not Map.playback_clock_ready: return\n\ttransform.origin.z = (Map.song_time_s - _spawn_time_s) * speed')
 return s.replace('func _process(delta: float)', 'func _process(_delta: float)')
edit('game/Arc/Arc.gd',sync_arc)

# TV viewing distance: keep the original per-cut values/animation, but use
# readable glyph tessellation and 2.8x the original physical text size.
edit('game/points_label.tscn',lambda s:sub(s,'font_size = 4\n','font_size = 32\npixel_size = 0.0035\n'))
# Add beside compose.py's existing cube edits. Uses its edit()/sub() helpers.
# Keep vendor untouched and record the generated file hashes through edit().
PARTICLE_LIFECYCLE_SOURCE = 'extends Node3D\nclass_name BeepCubeSliceParticles\n\n@onready var c1 := $Particles3D as GPUParticles3D\nvar _expires_at_msec := 0\n\nfunc _ready() -> void:\n\t# A cut disables the pooled cube. Its short-lived effect must still tick.\n\tprocess_mode = Node.PROCESS_MODE_ALWAYS\n\tif OS.get_name() in ["Android", "Web"]:\n\t\tc1.free()\n\t\tc1 = null\n\telse:\n\t\tc1.one_shot = true\n\treset()\n\nfunc reset() -> void:\n\t_expires_at_msec = 0\n\tvisible = false\n\tif is_instance_valid(c1): c1.emitting = false\n\tset_process(false)\n\nfunc fire() -> void:\n\tif not is_instance_valid(c1): return\n\t# Restart the burst on every reuse, not when the pooled note is spawned.\n\tvisible = true\n\tc1.restart() # restart also enables emission; do not restart from reset().\n\t_expires_at_msec = Time.get_ticks_msec() + ceili(c1.lifetime * 1000.0) + 150\n\tset_process(true)\n\nfunc _process(_delta: float) -> void:\n\t# Real-time expiry also bounds the effect after pauses or a stalled frame.\n\tif _expires_at_msec > 0 and Time.get_ticks_msec() >= _expires_at_msec:\n\t\treset()\n'
edit('game/BeepCube/BeepCube_SliceParticles.gd', lambda _s: PARTICLE_LIFECYCLE_SOURCE)
edit('game/BeepCube/BeepCube.gd', lambda s: sub(s,
 'func clear_from_track() -> void:\n\thide_cube()',
 'func clear_from_track() -> void:\n\tslice_particles.reset()\n\thide_cube()'))

# Synthetic grip travel is not measured arm travel and cannot add score.
edit('game/BeepCube/BeepCube.gd',lambda s:sub(s,
 '\t\tvar travel_distance_factor := controller.movement_aabb.get_longest_axis_size()\n\t\ttravel_distance_factor = clampf((travel_distance_factor-0.5)/0.5, 0.0, 1.0)',
 '\t\tvar travel_distance_factor: float = preload("res://switch_adapter/virtual_arm_score_guard.gd").travel_distance_factor(controller)'))

edit('game/Bomb/Bomb.gd',lambda s:s.replace('\tScoreboard.bad_cut(transform.origin)','\tScoreboard.bad_cut(transform.origin)\n\tget_tree().call_group("switch_feedback", "cut_feedback", "BOMB", 0, false)'))
edit('game/BeepSaber_Game.gd',lambda s:s.replace('\t\tsong_player.volume_db = -15.0','\t\tget_tree().call_group("switch_feedback", "cut_feedback", "WALL: DODGE / DUCK", 0, false)\n\t\tsong_player.volume_db = -15.0'))
edit('game/sabers/default/tail.gd',lambda s:s.replace('\tremove_child(mesh)\n\tget_tree().get_root().add_child.call_deferred(mesh)','\tmesh.top_level = true\n\tmesh.global_transform = Transform3D.IDENTITY'))
# Unparented UI templates must live until final destruction, not reparent exit_tree.
for path,var in [('game/ui/NameSelector/NameSelector.gd','_base_button'),('game/HighscorePanel.gd','_base_row')]:
 edit(path,lambda s,v=var:s+'\nfunc _notification(what: int) -> void:\n\tif what == NOTIFICATION_PREDELETE and is_instance_valid('+v+'):\n\t\t'+v+'.free()\n')
edit('game/scripts/Utils.gd',lambda s:func(func(s.replace('var thread_finished : Array[Thread] = []','var _fallback_mutex := Mutex.new()'),'custom_thread_wait_to_finish','''func custom_thread_wait_to_finish(thread: Thread):
	if thread.is_started(): return thread.wait_to_finish()
	_fallback_mutex.lock()
	var result = fake_thread_finished.get(thread)
	fake_thread_finished.erase(thread)
	_fallback_mutex.unlock()
	return result'''),'custom_thread_call','''func custom_thread_call(thread: Thread, function: Callable, params := []):
	if OS.get_name() != &"Web":
		var error := thread.start(function.bindv(params))
		if error == OK: return OK
	var result = function.callv(params)
	_fallback_mutex.lock()
	fake_thread_finished[thread] = result
	_fallback_mutex.unlock()
	return OK'''))
edit('game/scripts/SwingableRayCast/SwingableRayCast.gd',lambda s:s.replace('remove_child($debug_ball)', '$debug_ball.queue_free()'))
edit('game/Map.gd',lambda s:s.replace('if not note_data[i] is Dictionary: continue','if not note_data[i] is Dictionary:\n\t\t\t\ti += 1\n\t\t\t\tcontinue'))
# JSON numbers arrive as floats, while normalized adapters can supply integers.
edit('game/scripts/Utils.gd',lambda s:sub(s,'if dict.has(key) and dict[key] is float:\n\t\t@warning_ignore("unsafe_cast")\n\t\treturn dict[key] as float','if dict.has(key) and (dict[key] is float or dict[key] is int):\n\t\treturn float(dict[key])'))
# V4 adapters preserve the fixed upstream tree and existing gameplay models.
def v4_map_info(s):
 s=sub(s,'var version: String','var version: String\nvar audio_data_filename := ""')
 s+='''
static func new_v4(source: Dictionary, load_path: String) -> MapInfo:
	var decoded := preload("res://switch_adapter/beatmap_v4.gd").metadata(source)
	if not decoded.ok:
		vr.log_warning("V4 metadata: " + str(decoded.error))
		return null
	var info := new_v2(decoded.info, load_path)
	info.version = source.version
	info.audio_data_filename = decoded.audio_data
	for i in info.difficulty_beatmaps.size():
		info.difficulty_beatmaps[i].lightshow_filename = decoded.extras[i].lightshow
		info.difficulty_beatmaps[i].characteristic = decoded.extras[i].characteristic
	return info
'''
 return s
edit('game/BeatmapInfo/MapInfo.gd',v4_map_info)
def v4_chain_info(s):
 s=sub(s,'var color: int','var color: int\nvar slice_beats: Array = []')
 s=sub(s,'return ChainInfo.new(', 'var info := ChainInfo.new(')
 s+='\n\tinfo.slice_beats = chain_dict.get("_slice_beats", [])\n\treturn info\n'
 return s
edit('game/BeatmapInfo/ChainInfo.gd',v4_chain_info)
edit('game/Chain/ChainLink.gd',lambda s:sub(s,'beat = lerpf(chain_info.head_beat, chain_info.tail_beat, lerp_factor)','beat = float(chain_info.slice_beats[link_index]) if chain_info.slice_beats.size() == chain_info.slice_count else lerpf(chain_info.head_beat, chain_info.tail_beat, lerp_factor)'))

edit('game/BeatmapInfo/DifficultyInfo.gd',lambda s:sub(s,'var difficulty: String','var difficulty: String\nvar lightshow_filename := ""\nvar characteristic := "Standard"'))
edit('game/BeatmapInfo/DifficultyInfo.gd',lambda s:s+'''
func display_name() -> String:
\treturn difficulty + (" (" + characteristic + ")" if characteristic != "Standard" else "")
''')
edit('game/BeepSaberMainMenu.gd',lambda s:sub(sub(s,'diff_menu.add_item(diff.custom_name)','diff_menu.add_item(diff.display_name())'),'diff.difficulty + " / " + diff.custom_name','diff.display_name()'))
def v4_map(s):
 s=sub(s,'\telif info_dict.has("version"):\n', '\telif str(info_dict.get("version", "")).begins_with("4."):\n\t\treturn MapInfo.new_v4(info_dict, load_path)\n\telif info_dict.has("version"):\n')
 signature='static func load_beatmap(info: MapInfo, difficulty: DifficultyInfo, map_data: Dictionary) -> bool:\n'
 wrapper='''static var last_load_error := ""

static func load_beatmap(info: MapInfo, difficulty: DifficultyInfo, map_data: Dictionary) -> bool:
	last_load_error = ""
	# Never leave the previous song's notes/lights after an invalid new load.
	for stack in [note_stack, bomb_stack, obstacle_stack, arc_stack, chain_stack, event_stack]: stack.clear()
	if info.version.begins_with("4.") or str(map_data.get("version", "")).begins_with("4."):
		var decoded := preload("res://switch_adapter/beatmap_v4.gd").prepare(info.filepath, map_data, info.audio_data_filename, difficulty.lightshow_filename, info.beats_per_minute)
		if not decoded.ok:
			last_load_error = decoded.error
			vr.log_warning("Beatmap load: " + last_load_error)
			return false
		map_data = decoded.data
		for warning in decoded.get("warnings", []): vr.log_warning("V4 lighting: " + str(warning))
	return _load_normalized_beatmap(info, difficulty, map_data)

static func _load_normalized_beatmap(info: MapInfo, difficulty: DifficultyInfo, map_data: Dictionary) -> bool:
'''
 return sub(s,signature,wrapper)
edit('game/Map.gd',v4_map)
def stage_map(s):
 s=sub(s,'static var last_load_error := ""','static var last_load_error := ""\nstatic var stage_rotation: Dictionary = {}')
 s=sub(s,'\tlast_load_error = ""\n','\tlast_load_error = ""\n\tstage_rotation = {}\n\tvar stage_clock: Dictionary = {}\n')
 s=sub(s,'\t\tmap_data = decoded.data','\t\tstage_clock = decoded.get("rotation_clock", {})\n\t\tmap_data = decoded.data')
 s=sub(s,'\treturn _load_normalized_beatmap(info, difficulty, map_data)','''	var rotation := preload("res://switch_adapter/stage_rotation.gd").build(map_data,stage_clock)
	if not rotation.ok:
		last_load_error = rotation.error
		return false
	stage_rotation = rotation
	return _load_normalized_beatmap(info, difficulty, map_data)''')
 return s
edit('game/Map.gd',stage_map)
def stage_driver(s):
 s=sub(s,'var ring_rot_speed := 0.0','''const StageRotation = preload("res://switch_adapter/stage_rotation.gd")
var _ring_rotation_tween: Tween
var _ring_bases: Array[Basis] = []
var _ring_positions: Array[Vector3] = []
var _stage_rotation_tracks: Array = []
var ring_rot_speed := 0.0''')
 s=sub(s,'func _ready() -> void:\n','''func _ready() -> void:
	for ring in ring_holder.get_children():
		if ring is Node3D:
			_ring_bases.append(ring.basis)
			_ring_positions.append(ring.position)
''')
 s=sub(s,'\t# update the level animations','\tif disabled or not _stage_rotation_tracks.is_empty(): return\n\t# update the level animations')
 s=sub(s,'\t\t\t\tvar ringtween := ring_holder.create_tween()','''				if is_instance_valid(_ring_rotation_tween): _ring_rotation_tween.kill()
				_ring_rotation_tween = ring_holder.create_tween()
				var ringtween := _ring_rotation_tween''')
 s+='''
func reset_stage_motion(rotation_data: Dictionary = {}, legacy_rotation: bool = false) -> void:
	if is_instance_valid(_ring_rotation_tween): _ring_rotation_tween.kill()
	_ring_rotation_tween = null
	ring_rot_speed = 0.0
	ring_rot_inv_dir = false
	rings_in = false
	ring_anim_player.stop()
	left_laser_anim_player.speed_scale = 1.0
	right_laser_anim_player.speed_scale = 1.0
	_stage_rotation_tracks = [] if legacy_rotation else rotation_data.get("tracks",[])
	var index := 0
	for ring in ring_holder.get_children():
		if ring is Node3D:
			ring.basis = _ring_bases[index]
			ring.position = _ring_positions[index]
			index += 1
	update_stage_beat(0.0)

func update_stage_beat(beat: float) -> void:
	if disabled or _stage_rotation_tracks.is_empty(): return
	var index := 0
	for ring in ring_holder.get_children():
		if ring is Node3D:
			ring.basis = _ring_bases[index]
			if index < _stage_rotation_tracks.size():
				ring.rotate_z(-deg_to_rad(StageRotation.sample(_stage_rotation_tracks[index],beat)))
			index += 1
'''
 return s
edit('game/event_driver.gd',stage_driver)
def stage_color_driver(s):
 s=sub(s,'const StageRotation = preload("res://switch_adapter/stage_rotation.gd")','''const StageColors = preload("res://switch_adapter/stage_colors.gd")
var _stage_color_tracks: Array = []
var _stage_color_channels: Array = []
var _stage_color_protected: Dictionary = {}
var _stage_color_previous: Array[Color] = []
var _stage_channel_previous: Array[Color] = []
var _ring_original_materials: Array[Material] = []
var _ring_color_materials: Array[StandardMaterial3D] = []
const StageRotation = preload("res://switch_adapter/stage_rotation.gd")''')
 s=sub(s,'\t\t\t_ring_positions.append(ring.position)','''\t\t\t_ring_positions.append(ring.position)
			var material := (ring as MeshInstance3D).material_override
			_ring_original_materials.append(material)
			_ring_color_materials.append(material.duplicate() as StandardMaterial3D)''')
 s=sub(s,'func reset_stage_motion(rotation_data: Dictionary = {}, legacy_rotation: bool = false) -> void:\n','func reset_stage_motion(rotation_data: Dictionary = {}, legacy_rotation: bool = false) -> void:\n\t_clear_stage_colors()\n')
 s=sub(s,'\tif disabled or _stage_rotation_tracks.is_empty(): return','\tif disabled: return\n\tif _stage_rotation_tracks.is_empty():\n\t\t_apply_stage_colors(beat)\n\t\treturn')
 s=s.replace('\t\t\tif index < _stage_rotation_tracks.size():','\t\t\tif index < _stage_rotation_tracks.size():')
 s=s.rstrip()+'''
	_apply_stage_colors(beat)

func _clear_stage_colors() -> void:
	_stage_color_tracks = []
	_stage_color_channels = []
	_stage_color_protected = {}
	_stage_color_previous = []
	_stage_channel_previous = []
	for index in _ring_original_materials.size():
		(ring_holder.get_child(index) as MeshInstance3D).material_override = _ring_original_materials[index]

func configure_stage_colors(data: Dictionary, protected_channels: Dictionary, left: Color, right: Color) -> void:
	_stage_color_tracks = data.get("tracks",[])
	_stage_color_channels = data.get("channels",[])
	_stage_color_protected = protected_channels.duplicate()
	_stage_color_previous.resize(_stage_color_tracks.size())
	_stage_color_previous.fill(Color(-1,-1,-1,-1))
	_stage_channel_previous.resize(_stage_color_channels.size())
	_stage_channel_previous.fill(Color(-1,-1,-1,-1))
	left_color = left
	right_color = right
	for index in _stage_color_tracks.size():
		if not _stage_color_tracks[index].is_empty():
			(ring_holder.get_child(index) as MeshInstance3D).material_override = _ring_color_materials[index]
	update_stage_beat(0.0)

func _apply_stage_colors(beat: float) -> void:
	for index in _stage_color_tracks.size():
		var color := StageColors.sample(_stage_color_tracks[index],beat,left_color,right_color)
		if not color.is_equal_approx(_stage_color_previous[index]):
			var lit := (_ring_original_materials[index] as StandardMaterial3D).albedo_color + color
			lit.a = 1.0
			_ring_color_materials[index].albedo_color = lit
			_stage_color_previous[index] = color
	for channel in _stage_color_channels.size():
		if _stage_color_protected.has(channel): continue
		var color := StageColors.sample(_stage_color_channels[channel],beat,left_color,right_color)
		if color.is_equal_approx(_stage_channel_previous[channel]): continue
		_stage_channel_previous[channel] = color
		if color.v <= 0.001: turn_light_off(channel)
		else: turn_light_on(channel,color)
'''
 return s
edit('game/event_driver.gd',stage_color_driver)
edit('game/Map.gd',lambda s:sub(sub(sub(s,
 'static var stage_rotation: Dictionary = {}','static var stage_rotation: Dictionary = {}\nstatic var stage_colors: Dictionary = {}'),
 '\tstage_rotation = {}','\tstage_rotation = {}\n\tstage_colors = {}'),
 '\tstage_rotation = rotation','\tvar colors := preload("res://switch_adapter/stage_colors.gd").build(map_data,rotation.get("mapping",[]),stage_clock)\n\tif not colors.ok:\n\t\tlast_load_error = colors.error\n\t\treturn false\n\tstage_rotation = rotation\n\tstage_colors = colors'))

edit('game/scripts/GameState/Playing.gd',lambda s:sub(s,'\tvar look_ahead := current_beat + BEATS_AHEAD','\tgame.event_driver.update_stage_beat(current_beat)\n\tvar look_ahead := current_beat + BEATS_AHEAD'))
edit('game/BeepSaber_Game.gd',lambda s:sub(s,'initialize(event_driver, Map.event_stack, Map.color_left, Map.color_right)','initialize(event_driver, Map.event_stack, Map.color_left, Map.color_right, Map.stage_rotation, Map.stage_colors)'))
edit('game/BeepSaber_Game.gd',lambda s:sub(s,'func _main_menu_button() -> void:\n','func _main_menu_button() -> void:\n\tevent_driver.reset_stage_motion()\n'))


# 2D TV presentation reuses original controls; original virtual ray input is off.
edit('OQ_Toolkit/OQ_UI2D/scripts/OQ_UI2DCanvas.gd',lambda s:func(s,'_input','func _input(_event: InputEvent) -> void:\n\tpass'))
# Avoid original packaged song cover reference on the highscore template.
for p in OUT.rglob('*.tscn'):
 edit(p.relative_to(OUT),lambda s:re.sub(r'path="res://game/data/maps/[^\"]+"','path="res://game/data/beepsaber_logo.png"',s))
# Restore pinned catalog UI through our bounded transport/install adapters.
from restore_catalog import apply as restore_catalog
restore_catalog(OUT,edit,func,sub)
# Restore only controller haptics after the baseline compatibility patches.
from restore_haptics import apply as restore_haptics
restore_haptics(OUT,edit,func,sub)
# Include the referenced parser's attribution in both source and runtime.
shutil.copy2(ROOT/'licenses/OpenSaberPlus-MIT.txt',OUT/'LICENSE-OpenSaberPlus.txt')
# Own adapter files and frozen, already-reviewed motion foundation.
shutil.copytree(ROOT/'adapter',OUT/'switch_adapter',dirs_exist_ok=True)
for p in (REV/'vendor/probe-v040').glob('*.gd'):shutil.copy2(p,OUT/p.name)
for name in ['first_light','ember_drift','neon_tide']:
 dst=OUT/'songs'/name;shutil.copytree(REV/'assets'/name,dst)
 info=json.loads((dst/'Info.dat').read_text());info['_coverImageFilename']='cover.png';(dst/'Info.dat').write_text(json.dumps(info,ensure_ascii=False,indent=2))
 shutil.copy2(UP/'game/data/beepsaber_logo.png',dst/'cover.png')
 clean=ROOT/'clean_audio'/name/info['_songFilename']
 if (ROOT/'clean_audio').exists():
  assert clean.is_file(),clean
  shutil.copy2(clean,dst/info['_songFilename'])
  with (dst/'ORIGIN.txt').open('a') as f:f.write('\nSwitch 0.3 clean mix: stochastic hi-hats removed, random-noise snare replaced by a tonal backbeat. BPM, melody and exact duration unchanged. Reproduce: tools/generate_clean_audio.py. Not subjectively auditioned.\n')

export=(REV/'generated-project/export_presets.cfg').read_text();export=export.replace('exclude_filter="','exclude_filter="catalog_*.gd,restored_controls.gd,catalog-fixtures/*,');export=re.sub(r'^include_filter=.*$', 'include_filter="songs/*/*.dat,songs/*/ORIGIN.txt,switch_adapter/intro/clip.frames,LICENSE-OpenSaberPlus.txt"',export,flags=re.M);(OUT/'export_presets.cfg').write_text(export)
# Exported imports get new UIDs. Keep the reviewed path references and avoid
# dozens of stale imported-audio/texture UID warnings during native startup.
for p in OUT.rglob('*'):
 if p.suffix in ['.tscn','.tres','.material'] and p.read_bytes().startswith(b'['):
  s=p.read_text()
  s=re.sub(r'\[ext_resource[^\n]*',lambda m:re.sub(r' uid="uid://[^"]+"','',m[0]),s)
  p.write_text(s)
# Fail closed on retained external network entry points.
for p in OUT.rglob('*.gd'):
 code='\n'.join(l for l in p.read_text().splitlines() if not l.lstrip().startswith('#'))
 # The only inbound path is our default-off, explicitly enabled bounded local
 # upload adapter. The old uploader and loopback test wrapper are not shipped.
 rel=p.relative_to(OUT).as_posix()
 allowed_transport = rel in ('switch_adapter/lan_import_transport.gd','switch_adapter/bounded_import_transport.gd')
 assert not re.search(r'\b(UDPServer|WebSocketPeer)\b',code),p
 if not allowed_transport: assert not re.search(r'\b(TCPServer|StreamPeerTCP)\b',code),p
 if p.relative_to(OUT).as_posix() != 'switch_adapter/catalog_http.gd':
  assert not re.search(r'\bHTTPRequest\b',code),p
(OUT/'COMPOSITION.json').write_text(json.dumps({'upstream_commit':UP.name.split('-')[-1],'patched_files':changes,'network_policy':'explicit BeatSaver HTTPS allowlist; default-off opt-in bounded RFC1918 local upload, no wildcard bind, original unsafe downloader/uploader excluded', 'version':'0.3.5-dev','song_source':'rev3 original authored fixtures','hardware_verified':False},indent=2))
print('COMPOSED',OUT,'patched',len(changes))
