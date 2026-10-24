extends Node
const CoverPolicy = preload("res://switch_adapter/cover_policy.gd")
var _queue: Array = []
var _cache: Dictionary = {}
func load_texture(path: String, callback: Callable, main: bool, index: int) -> void:
	_queue.append([path, callback, main, index])
func _process(_dt: float) -> void:
	if _queue.is_empty(): return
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
				var extension := path.get_extension().to_lower()
				if CoverPolicy.allows(bytes, extension):
					var img := Image.new()
					var error := ERR_INVALID_DATA
					match extension:
						"jpg", "jpeg": error = img.load_jpg_from_buffer(bytes)
						"png": error = img.load_png_from_buffer(bytes)
						"webp": error = img.load_webp_from_buffer(bytes)
						"bmp": error = img.load_bmp_from_buffer(bytes)
					if error == OK and not img.is_empty():
						if maxi(img.get_width(), img.get_height()) > 512:
							var ratio := 512.0 / maxi(img.get_width(), img.get_height())
							img.resize(maxi(1,roundi(img.get_width()*ratio)),maxi(1,roundi(img.get_height()*ratio)))
						tex = ImageTexture.create_from_image(img)
		if tex: _cache[path] = tex
	if item[1].is_valid(): item[1].call(tex,item[2],item[3])
