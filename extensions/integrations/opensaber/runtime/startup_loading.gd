extends Node
## Show resource preparation before revealing the main menu.

var finished := false
var _game: Node
var _layer: CanvasLayer
var _root: ColorRect
var _loading: VBoxContainer
var _progress: ProgressBar
var _loading_label: Label
var _previous_disable_3d := false

func _ready() -> void:
	_game = get_parent()
	_layer = CanvasLayer.new()
	_layer.layer = 100
	add_child(_layer)
	_previous_disable_3d = get_viewport().disable_3d
	get_viewport().disable_3d = true
	_root = ColorRect.new()
	_root.color = Color.BLACK
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_layer.add_child(_root)
	_loading = VBoxContainer.new()
	_loading.name = "StartupResourceLoading"
	_loading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading.add_theme_constant_override("separation",18)
	_root.add_child(_loading)
	_progress = ProgressBar.new()
	_progress.show_percentage = false
	_progress.min_value = 0
	_progress.max_value = 100
	_progress.custom_minimum_size = Vector2(480,12)
	_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for entry in [["background",Color("242934")],["fill",Color("72d9ed")]]:
		var style := StyleBoxFlat.new()
		style.bg_color = entry[1]
		style.set_corner_radius_all(6)
		_progress.add_theme_stylebox_override(entry[0],style)
	_loading.add_child(_progress)
	_loading_label = Label.new()
	_loading_label.text = "Loading game resources…"
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_loading_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading.add_child(_loading_label)
	_game._render_preparation.progress_changed.connect(_update_loading_progress)
	_root.resized.connect(_layout)
	_layout()
	call_deferred("_prepare_resources")

func _layout() -> void:
	var scale := minf(_root.size.x/1280.0,_root.size.y/720.0)
	_loading.custom_minimum_size = Vector2(480,64)*scale
	_loading.size = _loading.custom_minimum_size
	_loading.position = Vector2((_root.size.x-_loading.size.x)*0.5,_root.size.y*0.5-6.0*scale)
	_loading.add_theme_constant_override("separation",roundi(18*scale))
	_progress.custom_minimum_size = Vector2(480,12)*scale
	_loading_label.add_theme_font_size_override("font_size",roundi(22*scale))

func _update_loading_progress(completed: int, total: int) -> void:
	_progress.value = 100.0*completed/total if total>0 else 0.0

func _prepare_resources() -> void:
	# Present the loading UI before doing cover work or drawing 3D assets.
	await _draw_frame()
	_game.menu._bg_img_loader.set_startup_paused(false)
	get_viewport().disable_3d = false
	await _game._render_preparation.prepare_before_menu(_game)
	_progress.value = 100.0
	await _draw_frame()
	_layer.hide()
	get_viewport().disable_3d = _previous_disable_3d
	finished = true

func _draw_frame() -> void:
	if DisplayServer.get_name() == "headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	await get_tree().process_frame

func _exit_tree() -> void:
	if not finished: get_viewport().disable_3d = _previous_disable_3d
