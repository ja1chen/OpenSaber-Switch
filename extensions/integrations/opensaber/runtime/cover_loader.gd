extends Node
const CoverPolicy = preload("res://switch_adapter/cover_policy.gd")
var _queue: Array = []
var _cache: Dictionary = {}
var _startup_paused := false

func set_startup_paused(paused: bool) -> void:
	_startup_paused = paused

func clear_pending() -> void:
	_queue.clear()

func load_texture(path: String, callback: Callable, main: bool, index: int) -> void:
	if main: _queue = _queue.filter(func(item: Array) -> bool: return not item[2])
	_queue.append([path, callback, main, index])
func _process(_dt: float) -> void:
	if _startup_paused or _queue.is_empty(): return
	var item: Array = _queue.pop_front()
	var path: String = item[0]
	var tex: Texture2D = _cache.get(path)
	if not tex:
		if path.begins_with("res://") and ResourceLoader.exists(path):
			tex = load(path) as Texture2D
		elif FileAccess.file_exists(path):
			var file := FileAccess.open(path, FileAccess.READ)
			if file and file.get_length() <= 4 * 1024 * 1024:
				var bytes := file.get_buffer(file.get_length())
				var img := CoverPolicy.decode(bytes)
				if img != null: tex = ImageTexture.create_from_image(img)
		if tex: _cache[path] = tex
	if item[1].is_valid(): item[1].call(tex,item[2],item[3])
