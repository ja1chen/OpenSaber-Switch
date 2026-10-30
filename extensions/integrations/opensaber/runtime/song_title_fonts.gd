extends RefCounted
## Local bundled CJK fallback only for user-provided song metadata.
## No translations, input method, network request, or system-font dependency.
const FONT_PATH := "res://switch_adapter/fonts/NotoSansCJKsc-Regular.otf"
var cjk: FontFile
var wrapped: Dictionary = {}
var bound_controls: Array[Control] = []
var _cjk_data: PackedByteArray
var _cjk_scopes: Dictionary = {}

func _get_cjk(scope: String = "ui") -> FontFile:
	if not _cjk_scopes.has(scope):
		if _cjk_data.is_empty():
			_cjk_data = FileAccess.get_file_as_bytes(FONT_PATH)
		# This engine's load_dynamic_font returns OK even when the read fails.
		if _cjk_data.size() != 16437296 or _cjk_data.slice(0, 4).get_string_from_ascii() != "OTTO":
			push_error("Bundled song-title font data is missing or incomplete")
			return null
		var font := FontFile.new()
		# Share immutable source bytes, never the native glyph/atlas caches.
		font.data = _cjk_data
		font.allow_system_fallback = false
		font.multichannel_signed_distance_field = false
		_cjk_scopes[scope] = font
		if scope == "ui": cjk = font
	return _cjk_scopes[scope]

func _wrap(base: Font, scope: String = "ui") -> Font:
	if base == null: return _get_cjk(scope)
	var id := "%s:%s" % [scope, base.get_instance_id()]
	if wrapped.has(id): return wrapped[id]
	var font: Font
	if base is FontFile:
		if base.data.is_empty():
			# Upstream themes contain empty FontFile proxies with serialized zero
			# metrics. Use the real fallback face instead of duplicating that cache.
			if base.fallbacks.is_empty(): return _get_cjk(scope)
			font = FontVariation.new()
			font.base_font = _wrap(base.fallbacks[0], scope)
		else:
			font = FontFile.new()
			font.data = base.data
			for property in ["antialiasing", "generate_mipmaps", "multichannel_signed_distance_field", "msdf_pixel_range", "msdf_size", "force_autohinter", "hinting", "subpixel_positioning", "keep_rounding_remainders", "oversampling", "fixed_size", "fixed_size_scale_mode"]:
				font.set(property, base.get(property))
			font.allow_system_fallback = false
	else:
		font = base.duplicate() as Font
		if font is FontVariation:
			font.base_font = _wrap(base.base_font, scope)
	wrapped[id] = font
	var fallbacks: Array[Font] = []
	for fallback in base.fallbacks:
		if base is FontFile and base.data.is_empty() and fallback == base.fallbacks[0]: continue
		var clean := _wrap(fallback, scope)
		if not fallbacks.has(clean): fallbacks.append(clean)
	# A variation also needs its cleaned base's fallback chain.
	if font is FontVariation and font.base_font != null:
		for fallback in font.base_font.fallbacks:
			if not fallbacks.has(fallback): fallbacks.append(fallback)
	var bundled := _get_cjk(scope)
	if bundled != null and not fallbacks.has(bundled): fallbacks.append(bundled)
	font.fallbacks = fallbacks
	return font

func _bind(control: Control) -> void:
	var names: Array[String] = ["font"]
	if control is RichTextLabel:
		names = ["normal_font", "bold_font", "italics_font", "bold_italics_font", "mono_font"]
	for name in names:
		control.add_theme_font_override(name, _wrap(control.get_theme_font(name)))
	bound_controls.append(control)

func apply_to_game(game: Node, catalog: Control) -> void:
	_bind(game.menu.songs_menu)
	_bind(game.menu.get_node("SongInfo_Label"))
	_bind(game.menu.get_node("Search_Button/Label"))
	_bind(catalog.item_list)
	_bind(catalog.get_node("song_data"))
	_bind(catalog.label) # Download/install status includes the selected title.
	_bind(catalog.mode_button) # May contain a pasted search term.
	_bind(catalog.goto_maps_by) # Song metadata can include a Chinese mapper name.
	_bind(game.pause_menu.ui_control.get_node("Label"))
	_bind(game.highscore_canvas.ui_control.get_node("Margin/VBox/LeftRight/VBox/SongInfo_Label"))
	var title := game.endscore.get_node("NameLabel") as MeshInstance3D
	var mesh := title.mesh.duplicate() as TextMesh
	var base_font: Font = mesh.font
	if base_font == null: base_font = game.get_node("SwitchAdapter").hint.get_theme_font("font")
	mesh.font = _wrap(base_font, "results")
	# The upstream 4 px TextMesh loses dense CJK strokes. Tessellate at 32 px
	# at a TV-sized result title while keeping the dense CJK strokes legible.
	if mesh.font_size < 32:
		mesh.pixel_size *= float(mesh.font_size) / 24.0
		mesh.font_size = 32
	title.mesh = mesh
