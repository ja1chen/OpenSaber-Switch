extends SceneTree
var game
func _initialize() -> void:
	Engine.max_fps=60
	_run.call_deferred()
func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png('/workspace/scratch/ac0c01ec848a/switch-original-integration/docs/0.3.2-dev/'+name+'.png')
	print('UPLOAD_RENDER_SAVED ',name)
func _run() -> void:
	game=load('res://game/BeepSaber_Game.tscn').instantiate()
	root.add_child(game)
	await create_timer(0.8).timeout
	var bridge=game.get_node('SwitchAdapter')
	var panel=bridge.lan_panel
	panel.address_provider=func(): return PackedStringArray(['192.168.1.50'])
	var ui_test=load('/workspace/scratch/ac0c01ec848a/switch-original-integration/tests/lan_ui_flow.gd')
	var mock=ui_test.MockTransport.new()
	panel.transport_factory=func(): return mock
	bridge.open_local_upload()
	await create_timer(0.3).timeout
	await shot('upload36-idle-cloud')
	panel.start_explicit()
	await create_timer(0.3).timeout
	await shot('upload36-active-mock-cloud')
	panel.cancel_and_close()
	await create_timer(0.2).timeout
	await shot('upload36-cancelled-cloud')
	print('UPLOAD_RENDER_COMPLETE mock_transport=true actual_listener_started=false cloud_only=true')
	bridge.request_exit()
