extends Node
## Complete real material/particle draws behind the startup loading screen.
## GLES compilation remains synchronous; progress follows completed draw batches.
signal progress_changed(completed: int, total: int)

var _load_error := ""
var _load_error_until := 0
var prepared := false
var preparing := false # A song load is waiting; startup warming is separate.
var warming := false
var cancelled := false
var runs := 0
var last_report: Dictionary = {}
var warm_report: Dictionary = {}
var completed_batches := 0
var total_batches := 0
var _game: Node
var _status: PanelContainer
var _label: Label
var _input_blocker: Control
var _stage: Node3D
var _focus: Control
var _started_usec := 0
var _stages: Array[Dictionary] = []
var _shader_before: Dictionary = {}
var _proxies: Array[GeometryInstance3D] = []
var _mesh_keys: Dictionary = {}

func cancel() -> void:
	# Cancel only the queued song; useful completed preparation is retained.
	cancelled = true

func record_stage(label: String, since_usec: int) -> void:
	if _stages.size() < 16:
		_stages.append({"stage":label,"wall_ms":(Time.get_ticks_usec()-since_usec)/1000.0})

func _shader_status() -> Dictionary:
	if Engine.has_singleton("NXMotion"):
		var backend := Engine.get_singleton("NXMotion")
		if backend.has_method("get_render_status"): return backend.get_render_status()
	return {}

func _draw_frame() -> void:
	if DisplayServer.get_name() == "headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	await get_tree().process_frame

func _ensure_status(game: Node) -> void:
	_game = game
	if is_instance_valid(_status): return
	var bridge := game.get_node("SwitchAdapter")
	_input_blocker = Control.new()
	_input_blocker.name = "SongStartInputBlocker"
	_input_blocker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_input_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_input_blocker.hide()
	bridge.layer.add_child(_input_blocker)
	_status = PanelContainer.new()
	_status.name = "SongPreparationStatus"
	_status.position = Vector2(292,590)
	_status.size = Vector2(946,48)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color("151923")
	style.set_content_margin_all(10)
	_status.add_theme_stylebox_override("panel",style)
	bridge.layer.add_child(_status)
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size",20)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.add_child(_label)
	_update_status()

func _menu_available() -> bool:
	if not is_instance_valid(_game): return false
	var bridge := _game.get_node("SwitchAdapter")
	return _game._startup_loading.finished and bridge.initialized and _game.gamestate == _game.gamestate_mapselection and not _game.map_source_dialogs.visible and not bridge.lan_panel.visible

func _process(_delta: float) -> void:
	_update_status()

func _update_status() -> void:
	if not is_instance_valid(_status): return
	var show_error := not _load_error.is_empty() and Time.get_ticks_msec() < _load_error_until
	_status.visible = _menu_available() and (preparing or show_error)
	_input_blocker.visible = preparing
	if prepared:
		_label.text = "Loading song…" if preparing else ""
	else:
		var progress := " %d/%d" % [completed_batches,_proxies.size()] if not _proxies.is_empty() else ""
		_label.text = "Preparing game…" + progress
	if preparing: _label.text += "   ·   B: Cancel"
	elif show_error: _label.text = "Cannot load song: " + _load_error

func prepare_before_menu(game: Node) -> void:
	_ensure_status(game)
	if prepared: return
	if warming:
		while warming: await get_tree().process_frame
		return
	warming = true
	# Present the loading bar before collecting or drawing any real resources.
	await _draw_frame()
	while not game.get_node("SwitchAdapter").initialized:
		await get_tree().process_frame
	await _warm_before_menu(game)

func _warm_before_menu(game: Node) -> void:
	runs += 1
	var started := Time.get_ticks_usec()
	var shader_before := _shader_status()
	_stage = Node3D.new()
	_stage.name = "RenderPreparationProxies"
	game.add_child(_stage)
	_copy_meshes(game.track)
	_copy_meshes(game.get_node("pre_renderer"))
	for saber: Node in [game.left_saber,game.right_saber]:
		_copy_meshes(saber.get_node("saber_holder"))
	var arc_script = load("res://game/Arc/Arc.gd")
	for material: Material in [arc_script.left_material,arc_script.right_material,arc_script.left_material_magnet,arc_script.right_material_magnet]:
		var arc_mesh := MeshInstance3D.new()
		arc_mesh.mesh = BoxMesh.new()
		arc_mesh.material_override = material
		_add_proxy(arc_mesh)
	var particle_materials: Dictionary = {}
	for node: Node in game.track.get_children():
		var source := node.get_node_or_null("SliceParticles/Particles3D") as GPUParticles3D
		if source == null: continue
		var key := source.process_material.get_instance_id()
		if particle_materials.has(key): continue
		particle_materials[key] = true
		var particles := source.duplicate(0) as GPUParticles3D
		particles.process_material = source.process_material
		particles.emitting = false
		particles.one_shot = false
		_add_proxy(particles)
	total_batches = _proxies.size()
	progress_changed.emit(0,total_batches)
	await _draw_frame()
	# One live proxy per completed draw, behind the opaque loading screen.
	for proxy: GeometryInstance3D in _proxies:
		proxy.show()
		if proxy is GPUParticles3D: proxy.restart()
		await _draw_frame()
		if proxy is GPUParticles3D:
			await _draw_frame()
			proxy.emitting = false
		proxy.hide()
		completed_batches += 1
		progress_changed.emit(completed_batches,total_batches)
	warm_report = {"proxies":_proxies.size(),"particle_materials":particle_materials.size(),"wall_ms":(Time.get_ticks_usec()-started)/1000.0,"gpu_draw_completed":DisplayServer.get_name() != "headless","shader_delta":_shader_delta(shader_before),"worker_thread_compilation":false,"phase":"before_menu"}
	_clear_proxies()
	prepared = true
	warming = false
	_update_status()
	print("STARTUP_PREPARATION ",JSON.stringify(warm_report))

func begin(game: Node) -> bool:
	_load_error = ""
	cancelled = false
	preparing = true
	_started_usec = Time.get_ticks_usec()
	_stages.clear()
	last_report = {}
	_shader_before = _shader_status()
	_ensure_status(game)
	_focus = get_viewport().gui_get_focus_owner()
	get_viewport().gui_release_focus()
	_update_status()
	# Keep the song selection visible and show status before synchronous file IO.
	await _draw_frame()
	record_stage("menu_wait",_started_usec)
	while (not prepared or not game._startup_loading.finished) and not cancelled: await get_tree().process_frame
	if cancelled: return false
	_update_status()
	await _draw_frame()
	return not cancelled

func _copy_meshes(node: Node) -> void:
	if node is MeshInstance3D and node.mesh != null:
		var source := node as MeshInstance3D
		# Reference the live material resources so preparation and play use
		# the same shader versions and uniform configuration.
		var key := str(source.mesh.get_instance_id()) + ":" + str(source.material_override.get_instance_id() if source.material_override else 0)
		for surface in source.mesh.get_surface_count():
			var material := source.get_surface_override_material(surface)
			key += ":" + str(material.get_instance_id() if material else 0)
		if not _mesh_keys.has(key):
			_mesh_keys[key] = true
			var proxy := MeshInstance3D.new()
			proxy.mesh = source.mesh
			proxy.material_override = source.material_override
			proxy.material_overlay = source.material_overlay
			proxy.cast_shadow = source.cast_shadow
			proxy.layers = source.layers
			for surface in source.mesh.get_surface_count():
				proxy.set_surface_override_material(surface, source.get_surface_override_material(surface))
			if source.mesh is ImmediateMesh:
				# A resting saber tail has no triangles. Use its actual UV-only
				# vertex layout and shared material without changing its history.
				var tail := ImmediateMesh.new()
				tail.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
				for point: Vector2 in [Vector2(-0.2,0),Vector2(0.2,0),Vector2(0,0.6)]:
					tail.surface_set_uv(point + Vector2(0.5,0.2))
					tail.surface_add_vertex(Vector3(point.x,point.y,0))
				tail.surface_end()
				proxy.mesh = tail
			_add_proxy(proxy)
	for child: Node in node.get_children(): _copy_meshes(child)

func _add_proxy(proxy: GeometryInstance3D) -> void:
	_stage.add_child(proxy)
	# Draw through the real camera behind the opaque startup overlay.
	# Scale affects transforms only, not shader resources.
	var camera := _game.get_node("XROrigin3D/XRCamera3D") as Camera3D
	var center: Vector2 = _game.get_viewport().get_visible_rect().get_center()
	proxy.global_position = camera.project_position(center,5.0)
	if proxy is GPUParticles3D: proxy.scale = Vector3.ONE * 0.025
	else: proxy.scale = Vector3.ONE * minf(1.0,0.35 / maxf(proxy.get_aabb().size.length(),0.001))
	proxy.visible = false
	proxy.extra_cull_margin = 2.0
	_proxies.append(proxy)

func _clear_proxies() -> void:
	if is_instance_valid(_stage):
		_stage.hide()
		_stage.queue_free()
	_stage = null
	_proxies.clear()
	_mesh_keys.clear()

func _shader_delta(before: Dictionary) -> Dictionary:
	var delta: Dictionary = {}
	var after := _shader_status()
	for key: String in after:
		if before.has(key): delta[key] = after[key] - before[key]
	return delta

func finish(success: bool) -> void:
	preparing = false
	_update_status()
	last_report = {"success":success,"cancelled":cancelled,"prepared":prepared,"wall_ms":(Time.get_ticks_usec()-_started_usec)/1000.0,"stages":_stages.duplicate(true),"shader_delta":_shader_delta(_shader_before),"warmup":warm_report.duplicate(true)}
	print("RENDER_PREPARATION ",JSON.stringify(last_report))
	if is_instance_valid(_focus) and _focus.is_visible_in_tree(): _focus.grab_focus()
	_focus = null

func show_load_error(message: String) -> void:
	_load_error = message
	_load_error_until = Time.get_ticks_msec() + 15000
	_update_status()
