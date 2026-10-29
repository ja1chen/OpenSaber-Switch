extends Node
## Shared TV interaction tokens. Border widths are measured in screen pixels,
## including the original VR canvases flattened at different scales.
const BACKGROUND := Color("0b1119")
const SURFACE := Color("161f2b")
const BORDER := Color("607286")
const TEXT := Color("eef4fa")
const MUTED := Color("8292a5")
const ACCENT := Color("58dfd0")
const INK := Color("082725")
var surface_root: Node

func install(target: Node) -> void:
	surface_root = target
	apply_tree(target)
	get_tree().node_added.connect(_node_added)

func _node_added(node: Node) -> void:
	_apply_later.call_deferred(node)

func _apply_later(node: Node) -> void:
	if is_instance_valid(node) and is_instance_valid(surface_root) and surface_root.is_ancestor_of(node): apply_tree(node)

func _scale(control: Control) -> float:
	return maxf(0.1,control.get_global_transform().get_scale().abs().x)

func box(control: Control, fill: Color, border: Color, pixels: float = 1.0) -> StyleBoxFlat:
	var result := StyleBoxFlat.new()
	result.bg_color = fill; result.border_color = border
	result.set_border_width_all(maxi(1,roundi(pixels/_scale(control))))
	result.set_corner_radius_all(roundi(6.0/_scale(control)))
	return result

func focus_box(control: Control) -> StyleBoxFlat:
	return box(control,Color.TRANSPARENT,ACCENT,3)

func apply_tree(node: Node) -> void:
	if node is Control: apply_control(node)
	for child in node.get_children(): apply_tree(child)

func apply_control(control: Control) -> void:
	if control.get_meta("switch_tv_styled",false): return
	control.set_meta("switch_tv_styled",true)
	if control is Button:
		control.focus_entered.connect(_button_state.bind(control))
		control.focus_exited.connect(_button_state.bind(control))
		_button_state(control)
		if control is OptionButton: _popup(control.get_popup(),control)
	elif control is ItemList:
		control.focus_entered.connect(_list_state.bind(control))
		control.focus_exited.connect(_list_state.bind(control))
		control.add_theme_stylebox_override("panel",box(control,BACKGROUND,BORDER))
		control.add_theme_stylebox_override("focus",focus_box(control))
		control.add_theme_stylebox_override("selected",box(control,Color("263b49"),BORDER))
		control.add_theme_stylebox_override("selected_focus",box(control,ACCENT,ACCENT,2))
		control.add_theme_stylebox_override("selected_unfocus",box(control,Color("263b49"),BORDER))
		control.add_theme_stylebox_override("cursor",focus_box(control))
		control.add_theme_stylebox_override("cursor_unfocused",box(control,Color.TRANSPARENT,BORDER))
		control.add_theme_color_override("font_color",TEXT)
		_list_state(control)
		control.add_theme_color_override("font_hovered_color",TEXT)
	elif control is SpinBox:
		control.focus_entered.connect(_spin_state.bind(control))
		control.focus_exited.connect(_spin_state.bind(control))
		var edit: LineEdit = control.get_line_edit()
		edit.focus_entered.connect(_spin_state.bind(control))
		edit.focus_exited.connect(_spin_state.bind(control))
		_spin_state(control)
	elif control is LineEdit or control is TextEdit:
		control.add_theme_stylebox_override("normal",box(control,BACKGROUND,BORDER))
		control.add_theme_stylebox_override("focus",focus_box(control))
		control.add_theme_stylebox_override("read_only",box(control,SURFACE,BORDER))
		control.add_theme_color_override("font_color",TEXT)
		control.add_theme_color_override("caret_color",ACCENT)
	elif control is Panel or control is PanelContainer:
		control.add_theme_stylebox_override("panel",box(control,BACKGROUND,BORDER,2))
	elif control is ProgressBar:
		control.add_theme_stylebox_override("background",box(control,SURFACE,BORDER))
		control.add_theme_stylebox_override("fill",box(control,ACCENT,ACCENT))
	elif control is Slider:
		control.add_theme_stylebox_override("grabber_area",box(control,SURFACE,BORDER))
		control.add_theme_stylebox_override("grabber_area_highlight",box(control,ACCENT,ACCENT))
		control.add_theme_stylebox_override("slider",box(control,SURFACE,BORDER))
		control.add_theme_stylebox_override("focus",focus_box(control))

func _list_state(list: ItemList) -> void:
	if is_instance_valid(list): list.add_theme_color_override("font_selected_color",INK if list.has_focus() else TEXT)

func _spin_state(spin: SpinBox) -> void:
	if not is_instance_valid(spin): return
	var edit := spin.get_line_edit()
	if not is_instance_valid(edit): return
	var focused := spin.has_focus() or edit.has_focus()
	edit.add_theme_stylebox_override("normal",box(edit,BACKGROUND,ACCENT if focused else BORDER,3 if focused else 1))

func _button_state(button: Button) -> void:
	if not is_instance_valid(button): return
	var focused := button.has_focus() and not button.disabled
	var normal := box(button,ACCENT if focused else SURFACE,ACCENT if focused else BORDER,2)
	for side in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]: normal.set_content_margin(side,6.0/_scale(button))
	button.add_theme_stylebox_override("normal",normal)
	button.add_theme_stylebox_override("hover",box(button,ACCENT if focused else Color("223b45"),ACCENT,2))
	# A toggle's pressed style describes its value, not controller focus. Keep
	# inactive rows neutral; the switch icon still shows whether it is on.
	if button is CheckButton or button is CheckBox:
		button.add_theme_stylebox_override("pressed",box(button,ACCENT if focused else SURFACE,ACCENT if focused else BORDER,2))
	else:
		button.add_theme_stylebox_override("pressed",box(button,Color("35b8ac") if focused else Color("223b45"),ACCENT,2))
	button.add_theme_stylebox_override("hover_pressed",button.get_theme_stylebox("pressed"))
	button.add_theme_stylebox_override("disabled",box(button,Color("111923"),Color("354351")))
	button.add_theme_stylebox_override("focus",focus_box(button))
	for key in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_hover_pressed_color"]:
		button.add_theme_color_override(key,INK if focused else TEXT)
	button.add_theme_color_override("font_disabled_color",MUTED)
	button.add_theme_color_override("icon_normal_color",INK if focused else TEXT)
	button.add_theme_color_override("icon_focus_color",INK)
	button.add_theme_color_override("icon_disabled_color",MUTED)
	# Compound source cards draw their description through a child label.
	# Only recolor text inside the button; search-summary labels sit outside it.
	for child in button.find_children("*","Control",true,false):
		if (child is Label or child is RichTextLabel) and button.get_global_rect().grow(1).encloses(child.get_global_rect()):
			child.add_theme_color_override("default_color" if child is RichTextLabel else "font_color",MUTED if button.disabled else (INK if focused else TEXT))
	if button is ColorPickerButton: button.add_theme_stylebox_override("normal",box(button,Color.TRANSPARENT,BORDER,2))

func _popup(popup: PopupMenu, owner: Control) -> void:
	popup.add_theme_stylebox_override("panel",box(owner,BACKGROUND,BORDER,2))
	popup.add_theme_stylebox_override("hover",box(owner,ACCENT,ACCENT,2))
	popup.add_theme_color_override("font_color",TEXT)
	popup.add_theme_color_override("font_hover_color",INK)
	popup.add_theme_color_override("font_disabled_color",MUTED)
