extends Node
## A short supplied clip using the pinned runtime's JPG/WAV support.
## JPEG work stays off the main thread; only one texture is uploaded per frame.

const FRAMES_PATH := "res://switch_adapter/intro/clip.frames"
const AUDIO_PATH := "res://switch_adapter/intro/clip.wav"
const MARGIN := 40.0
const MAX_VIDEO_SIZE := Vector2(720,480)
const CORNER_RADIUS := 24.0
const FADE_SECONDS := 0.4
var finished := false
var playing := false
var phase := "loading"
var displayed_index := -1
var displayed_frames := 0
var position_seconds := 0.0
var report: Dictionary = {}
var _game: Node
var _layer: CanvasLayer
var _root: ColorRect
var _picture: TextureRect
var _warm_cover: ColorRect
var _loading: VBoxContainer
var _progress: ProgressBar
var _loading_label: Label
var _completion_started := false
var loading_frame_presented := false
var _audio: AudioStreamPlayer
var _texture: ImageTexture
var _worker := Thread.new()
var _mutex := Mutex.new()
var _wake := Semaphore.new()
var _stopping := false
var _requested := 0
var _decoded_index := -1
var _decoded: Image
var _decode_failed := false
var _payload := PackedByteArray()
var _offsets: Array = []
var _fps := 24.0
var _duration := 0.0
var _source_size := Vector2.ZERO
var _started_usec := 0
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
	_picture = TextureRect.new()
	_picture.hide()
	_picture.modulate.a = 0.0
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = preload("res://switch_adapter/intro_round_corners.gdshader")
	_picture.material = material
	_root.add_child(_picture)
	_warm_cover = ColorRect.new()
	_warm_cover.color = Color.BLACK
	_warm_cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_warm_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_warm_cover)
	_loading = VBoxContainer.new()
	_loading.name = "StartupResourceLoading"
	_loading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading.add_theme_constant_override("separation",18)
	_loading.hide()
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
	_audio = AudioStreamPlayer.new()
	_audio.bus = &"Master"
	_audio.volume_db = -80.0
	add_child(_audio)
	call_deferred("_run")

func _layout() -> void:
	var scale := minf(_root.size.x/1280.0,_root.size.y/720.0)
	var bounds := (_root.size-Vector2.ONE*MARGIN*scale*2.0).min(MAX_VIDEO_SIZE*scale).max(Vector2.ONE)
	var size := bounds
	if _source_size.x>0 and _source_size.y>0:
		size = _source_size*minf(bounds.x/_source_size.x,bounds.y/_source_size.y)
	_picture.size = size
	_picture.position = (_root.size-size)*0.5
	_picture.material.set_shader_parameter("image_size",size)
	_picture.material.set_shader_parameter("radius_px",CORNER_RADIUS*scale)
	_loading.custom_minimum_size = Vector2(480,64)*scale
	_loading.size = _loading.custom_minimum_size
	_loading.position = Vector2((_root.size.x-_loading.size.x)*0.5,_root.size.y*0.5-6.0*scale)
	_loading.add_theme_constant_override("separation",roundi(18*scale))
	_progress.custom_minimum_size = Vector2(480,12)*scale
	_loading_label.add_theme_font_size_override("font_size",roundi(22*scale))

func content_rect() -> Rect2:
	if _source_size.x <= 0 or _source_size.y <= 0: return Rect2()
	var factor := minf(_picture.size.x/_source_size.x,_picture.size.y/_source_size.y)
	var size := _source_size*factor
	return Rect2(_picture.global_position+(_picture.size-size)*0.5,size)

func _load_clip() -> bool:
	var file := FileAccess.open(FRAMES_PATH,FileAccess.READ)
	if file == null or file.get_length()>16*1024*1024 or file.get_length()<12: return false
	if file.get_buffer(8).get_string_from_ascii() != "OSINTRO1": return false
	var header_size := file.get_32()
	if header_size>32768 or header_size>file.get_length()-12: return false
	var header = JSON.parse_string(file.get_buffer(header_size).get_string_from_utf8())
	if not header is Dictionary: return false
	_offsets = header.get("offsets",[])
	_fps = float(header.get("fps",0))
	_duration = float(header.get("duration",0))
	_source_size = Vector2(header.get("width",0),header.get("height",0))
	if _offsets.size()<2 or _offsets.size()>721 or _fps<=0 or _fps>60 or _duration<=0 or _duration>30: return false
	if _source_size.x<=0 or _source_size.y<=0 or _source_size.x>1920 or _source_size.y>1920: return false
	_payload = file.get_buffer(file.get_length()-file.get_position())
	if int(_offsets[0])!=0 or int(_offsets[-1])!=_payload.size(): return false
	for i in _offsets.size()-1:
		if int(_offsets[i+1])<=int(_offsets[i]) or int(_offsets[i])<0: return false
	_audio.stream = load(AUDIO_PATH) as AudioStream
	return _audio.stream != null

func _run() -> void:
	if not _load_clip():
		push_error("STARTUP_INTRO: invalid packaged clip")
		_complete(false)
		return
	if _worker.start(_decode_loop) != OK:
		_complete(false)
		return
	_wake.post()
	_layout()
	# Keep the engine's existing boot logo as the only logo. Once the scene
	# starts, this opaque layer goes directly to the clip without another splash.
	var wait_started := Time.get_ticks_msec()
	while displayed_index<0 and not _decode_failed:
		if Time.get_ticks_msec()-wait_started>5000: break
		await get_tree().process_frame
	if displayed_index<0:
		_complete(false)
		return
	_picture.modulate.a = 1.0
	_picture.show()
	phase = "clip"
	# Compile/draw the real image behind black before starting the fade/audio;
	# a fully transparent image could otherwise be culled during preparation.
	if DisplayServer.get_name()=="headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	await get_tree().process_frame
	_picture.modulate.a = 0.0
	_warm_cover.hide()
	_started_usec = Time.get_ticks_usec()
	playing = true
	_audio.play()

func _decode_loop() -> void:
	var last := -1
	while true:
		_wake.wait()
		_mutex.lock()
		var stop := _stopping
		var index := _requested
		_mutex.unlock()
		if stop: return
		if index==last: continue
		var frame := Image.new()
		var result := frame.load_jpg_from_buffer(_payload.slice(int(_offsets[index]),int(_offsets[index+1])))
		_mutex.lock()
		if result==OK and frame.get_size()==Vector2i(_source_size):
			_decoded = frame
			_decoded_index = index
		else: _decode_failed = true
		_mutex.unlock()
		last = index

func _process(_dt: float) -> void:
	if finished: return
	_mutex.lock()
	var frame := _decoded
	var index := _decoded_index
	_decoded = null
	_mutex.unlock()
	if frame != null and index>displayed_index:
		if _texture == null:
			_texture = ImageTexture.create_from_image(frame)
			_picture.texture = _texture
		else: _texture.update(frame)
		displayed_index = index
		displayed_frames += 1
	if not playing: return
	var elapsed := float(Time.get_ticks_usec()-_started_usec)/1000000.0
	# Use the soundtrack clock when it is available; silence/muted output still
	# completes via wall time. Slow draws drop stale frames rather than drift.
	var audio_time := _audio.get_playback_position()+AudioServer.get_time_since_last_mix()-AudioServer.get_output_latency()
	var position := maxf(0.0,audio_time) if _audio.playing else elapsed
	position_seconds = position
	var fade := minf(smoothstep(0.0,FADE_SECONDS,position),smoothstep(0.0,FADE_SECONDS,_duration-position))
	_picture.modulate.a = fade
	_audio.volume_db = linear_to_db(maxf(fade,0.0001))
	if position>=_duration or elapsed>=_duration+0.25:
		playing = false
		phase = "ending"
		_picture.modulate.a = 0.0
		_audio.stop()
		_finish_after_black()
		return
	var target := mini(floori(position*_fps),_offsets.size()-2)
	_mutex.lock()
	var request := target!=_requested
	_requested = target
	_mutex.unlock()
	if request: _wake.post()

func _finish_after_black() -> void:
	# Present a completely black final frame before presenting resource loading.
	if DisplayServer.get_name()=="headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	await get_tree().process_frame
	_complete(not _decode_failed)

func _stop_worker() -> void:
	_mutex.lock()
	_stopping = true
	_mutex.unlock()
	if _worker.is_started():
		_wake.post()
		_worker.wait_to_finish()

func _update_loading_progress(completed: int, total: int) -> void:
	_progress.value = 100.0*completed/total if total>0 else 0.0

func _complete(success: bool) -> void:
	if _completion_started: return
	_completion_started = true
	var clip_elapsed := float(Time.get_ticks_usec()-_started_usec)/1000000.0 if _started_usec>0 else 0.0
	playing = false
	_audio.stop()
	_stop_worker()
	_payload.clear()
	_decoded = null
	_picture.texture = null
	_texture = null
	_picture.hide()
	_warm_cover.hide()
	phase = "preparing"
	_loading.show()
	_layout()
	# Present the UI with 3D still disabled, before any expensive scene draw.
	if DisplayServer.get_name()=="headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	await get_tree().process_frame
	loading_frame_presented = true
	# Restore 3D drawing under the black overlay so actual shaders are prepared.
	get_viewport().disable_3d = false
	await _game._render_preparation.prepare_before_menu(_game)
	_progress.value = 100.0
	if DisplayServer.get_name()=="headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	await get_tree().process_frame
	_loading.hide()
	_layer.hide()
	get_viewport().disable_3d = _previous_disable_3d
	finished = true
	phase = "done"
	report = {"success":success,"frames_displayed":displayed_frames,"duration":_duration,"clip_elapsed_seconds":clip_elapsed,"fade_in_seconds":FADE_SECONDS,"fade_out_seconds":FADE_SECONDS,"resources_prepared":_game._render_preparation.prepared,"rendered":DisplayServer.get_name()!="headless"}
	print("STARTUP_INTRO ",JSON.stringify(report))

func _exit_tree() -> void:
	_stop_worker()
	if is_instance_valid(_audio): _audio.stop()
	if not finished: get_viewport().disable_3d = _previous_disable_3d
