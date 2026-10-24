extends RefCounted
## Local bundled CJK fallback only for user-provided song metadata.
## No translations, input method, network request, or system-font dependency.
const FONT_PATH := "res://switch_adapter/fonts/NotoSansCJKsc-Regular.otf"
var cjk: FontFile
var wrapped: Dictionary = {}
var bound_controls: Array[Control] = []

func _get_cjk() -> FontFile:
	if cjk == null:
		cjk = FontFile.new()
		var error := cjk.load_dynamic_font(FONT_PATH)
		if error != OK:
			push_error("Bundled song-title font failed to load: %s" % error)
			return null
		# load_dynamic_font resets this property, so set it after loading.
		cjk.allow_system_fallback = false
		cjk.multichannel_signed_distance_field = false
	return cjk

func _wrap(base: Font) -> Font:
	if base == null: return _get_cjk()
	var id := base.get_instance_id()
	if wrapped.has(id): return wrapped[id]
	var font := base.duplicate() as Font
	wrapped[id] = font
	if font is FontFile: font.allow_system_fallback = false
	var fallbacks: Array[Font] = []
	for fallback in base.fallbacks:
		fallbacks.append(_wrap(fallback))
	var bundled := _get_cjk()
	if bundled != null: fallbacks.append(bundled)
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
	mesh.font = _wrap(base_font)
	# The upstream 4 px TextMesh loses dense CJK strokes. Tessellate at 32 px
	# at a readable 2x title size; all other result fields remain unchanged.
	if mesh.font_size < 32:
		mesh.pixel_size *= float(mesh.font_size) / 16.0
		mesh.font_size = 32
	title.mesh = mesh
