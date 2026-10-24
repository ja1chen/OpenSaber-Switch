extends SceneTree
var game
var bridge
var out := "/workspace/scratch/ac0c01ec848a/saber-motion-modes/evidence/render"
func frames(n: int=3) -> void:
 for i in n: await process_frame
func shot(name: String) -> void:
 await frames()
 await RenderingServer.frame_post_draw
 root.get_texture().get_image().save_png(out+"/"+name+".png")
func _initialize() -> void: call_deferred("run")
func run() -> void:
 DirAccess.make_dir_recursive_absolute(out)
 game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
 await frames(60)
 bridge=game.get_node("SwitchAdapter")
 bridge.mode_button.grab_focus();await shot("01-menu")
 bridge.open_control_modes();await shot("02-mode-panel")
 bridge.mode_panel._armed=true;bridge.mode_panel._choose("dynamic");await frames()
 game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0]);await frames(50)
 await shot("03-playing")
 game._transition_game_state(game.gamestate_paused);await frames(3)
 bridge.mode_button.grab_focus();await shot("04-paused")
 bridge.open_control_modes();await shot("05-pause-mode-panel")
 print("MODE_RENDER_DONE")
 bridge.request_exit()
