"""Reviewed transport/install substitutions for the pinned original catalog UI.
This is called by compose.py; it never edits the immutable upstream.
"""
import re

def apply(out, edit, func, sub):
    def panel(s):
        s=s.replace('class_name BeatSaverPanel','''class_name BeatSaverPanel
const CatalogPolicy = preload("res://switch_adapter/catalog_policy.gd")
const CatalogInstaller = preload("res://switch_adapter/safe_song_install.gd")
var allow_music_requests := true # Cloud public-metadata tests explicitly set false.
var _install_thread: Thread
var _installer: RefCounted
var _download_active := false
var _download_temp := ""
var _cancel_button: Button
''')
        s=s.replace(' as HTTPRequest','')
        s=s.replace('int(Utils.get_float(Utils.get_dict(song_info, "uploader", {}), "id", -1))', 'int(song_info.get("uploader", {}).get("id", -1))')
        s=s.replace('\tUI_AudioEngine.attach_children(self)','''	UI_AudioEngine.attach_children(self)
	httpreq.purpose = "metadata"
	httpdownload.purpose = "archive"
	httpcoverdownload.purpose = "cover"
	httppreviewdownload.purpose = "preview"
	item_list.clear()
	_cancel_button = Button.new()
	_cancel_button.text = "Cancel downloads"
	_cancel_button.position = Vector2(20, 880)
	_cancel_button.size = Vector2(280, 56)
	_cancel_button.pressed.connect(cancel_downloads)
	add_child(_cancel_button)
	($song_data as RichTextLabel).bbcode_enabled = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Separate status from action row. The original narrow label collided with
	# a cancel button after scaling the VR panel to a 720p TV canvas.
	label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	label.position = Vector2(20, 784)
	label.size = Vector2(1496, 76)
	mode_button.position.x = 244
	mode_button.size.x = 400
	item_list.offset_bottom = -184
	$source.hide()
	$song_data.offset_bottom = -184

''',1)
        s=s.replace('func _show() -> void:\n','''func _show() -> void:
	for transport in [httpreq,httpdownload,httpcoverdownload,httppreviewdownload]: transport.network_allowed = true
	if has_meta("switch_canvas"):
		get_meta("switch_canvas")._show()
		show()
		_on_BeatSaverPanel_visibility_changed()
		item_list.grab_focus.call_deferred()
		return
''')
        s=s.replace('func update_list(req: BeatSaverRequest) -> void:\n', 'func update_list(req: BeatSaverRequest) -> void:\n\thttppreviewdownload.cancel_request()\n\tmain_menu_ref.song_preview.stop()\n')
        s=s.replace('func _hide() -> void:\n', 'func _hide() -> void:\n\tif has_meta("switch_canvas"):\n\t\tget_meta("switch_canvas")._hide()\n\t\thide()\n\t\treturn\n')
        s=s.replace('https://beatsaver.com/api/','https://api.beatsaver.com/')
        # Only our policy can build API request URLs, including encoded query.
        start=s.index('\tmatch req.type:'); end=s.index('\nfunc _add_to_back_stack',start)
        s=s[:start]+'''	mode_button.text = "Refresh popular" if req.type == "list" else "Show popular"
	mode_button.tooltip_text = "Reload popular songs" if req.type == "list" else "Return to popular songs"
	label.text = "Loading popular songs..." if req.type == "list" else "Loading results..."
	label.visible = true
	var url := CatalogPolicy.request_url(req.type, req.page, req.data)
	httpreq.request(url)
'''+s[end:]
        s=func(s,'_on_mode_button_up','''func _on_mode_button_up() -> void:
	if prev_request == null or prev_request.type != "list" or prev_request.data != "plays":
		_add_to_back_stack(prev_request)
	current_list = 0
	prev_request = BeatSaverRequest.new()
	prev_request.page = 0
	prev_request.type = "list"
	prev_request.data = "plays"
	update_list(prev_request)
''')
        s=s.replace('if item_selected >= 0 && song_data.size():','if item_selected >= 0 and item_selected < song_data.size():')
        s=func(s,'_on_HTTPRequest_request_completed','''func _on_HTTPRequest_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result == 0 and response_code == 200:
		var parsed := CatalogPolicy.parse_page(body)
		if parsed.ok:
			next_page_available = -1 if parsed.end else prev_page_available + 1
			_current_cover_to_download = song_data.size()
			for raw: Dictionary in parsed.docs:
				var song := BeatSaverSongInfo.new(raw)
				var index := item_list.add_item(song.name)
				item_list.set_item_icon(index, placeholder_cover)
				item_list.set_item_tooltip(index, "Map author: " + song.level_author_name)
				song_data.append(song)
			label.text = "%d results. Download only music you are allowed to use." % song_data.size()
		else: label.text = parsed.error
	else: label.text = "Catalog unavailable: " + httpreq.last_error
	label.visible = true
	mode_button.disabled = false
	($back as Button).visible = not back_stack.is_empty()
	_scroll_page_request_pending = false
	_update_all_covers()
''')
        s=s.replace('\titem_selected = index\n','\tif index < 0 or index >= song_data.size(): return\n\titem_selected = index\n',1)
        s=s.replace('[center]%s By %s[/center]','%s By %s').replace('[center]Description:[/center]','Description:')
        s=s.replace("\thttppreviewdownload.request(version['previewURL'])", "\thttppreviewdownload.cancel_request()\n\tmain_menu_ref.song_preview.stop()\n\tif allow_music_requests: httppreviewdownload.request(version['previewURL'])")
        s=func(s,'_on_download_button_up','''func _on_download_button_up() -> void:
	if not allow_music_requests:
		label.text = "Music requests disabled in metadata-only validation"
		return
	if item_selected < 0 or item_selected >= song_data.size(): return
	if downloading.size() >= 16:
		label.text = "Download queue is full (16 songs)"
		return
	var version: Dictionary = song_data[item_selected].versions[0]
	for item in downloading:
		if item[1].hash == version.hash: return
	downloading.append([song_data[item_selected].name, version])
	download_next()
''')
        s=func(s,'download_next','''func download_next() -> void:
	if _download_active or downloading.is_empty(): return
	if DirAccess.make_dir_recursive_absolute("user://OpenSaber/temp") != OK:
		label.text = "Cannot create download temporary directory"
		return
	_download_active = true
	_download_temp = "user://OpenSaber/temp/catalog-%s.zip" % Crypto.new().generate_random_bytes(12).hex_encode()
	httpdownload.download_file = _download_temp
	httpdownload.request(downloading[0][1].downloadURL)
	label.text = "Downloading: %s (%d queued)" % [downloading[0][0], downloading.size()-1]
	label.visible = true
''')
        s=func(s,'_on_HTTPRequest_download_completed','''func _on_HTTPRequest_download_completed(result: int, _response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if not _download_active: return
	if result != 0:
		_finish_download(false, "Download failed: " + httpdownload.last_error)
		return
	label.text = "Validating and installing: " + str(downloading[0][0])
	_installer = CatalogInstaller.new()
	_install_thread = Thread.new()
	var error := _install_thread.start(_installer.install_zip.bind(_download_temp))
	if error != OK:
		_install_thread = null
		_finish_download(false, "Could not start installation worker")
''')
        s=func(s,'_on_search_button_up','''func _on_search_button_up() -> void:
	keyboard._show()
	get_tree().call_group("switch_feedback", "focus_online_keyboard")
''')
        s=s.replace('if selected_song.uploader_id == -1: return', 'if selected_song == null or selected_song.uploader_id == -1: return')
        s=s.replace('var scroll_ratio := (new_value + v_scroll.page) / scroll_range','if scroll_range <= 0.0 or prev_request == null: return\n\tvar scroll_ratio := (new_value + v_scroll.page) / scroll_range')
        s=func(s,'_update_cover','''func _update_cover(result: int, _response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result == 0 and _current_cover_to_download < item_list.item_count:
		var img := preload("res://switch_adapter/cover_policy.gd").decode(body)
		if img != null:
			item_list.set_item_icon(_current_cover_to_download, ImageTexture.create_from_image(img))
	_current_cover_to_download += 1
	update_next_cover()
''')
        s=func(s,'_on_BeatSaverPanel_visibility_changed','''func _on_BeatSaverPanel_visibility_changed() -> void:
	if not httpreq.network_allowed: return # No request on boot/hidden scene setup.
	if _is_first_show:
		var request := BeatSaverRequest.new()
		request.page = 0
		request.type = "list"
		request.data = "plays"
		prev_request = request
		update_list(request)
		_is_first_show = false
''')
        s=func(s,'_on_CloseButton_pressed','''func _on_CloseButton_pressed() -> void:
	httpreq.cancel_request()
	httpcoverdownload.cancel_request()
	httppreviewdownload.cancel_request()
	main_menu_ref.song_preview.stop()
	self._hide()
	get_tree().call_group("switch_feedback", "catalog_closed")
''')
        s+='''
func _process(_dt: float) -> void:
	if _install_thread != null and _install_thread.is_started() and not _install_thread.is_alive():
		var result: Dictionary = _install_thread.wait_to_finish()
		_install_thread = null
		_installer = null
		var message: String = "Installed: " + result.get("song_name", "song") if result.ok else result.error
		if result.has("cleanup_warning"): message += " | " + str(result.cleanup_warning)
		_finish_download(result.ok, message)

func _finish_download(ok: bool, message: String) -> void:
	if not _download_temp.is_empty() and FileAccess.file_exists(_download_temp): DirAccess.remove_absolute(_download_temp)
	_download_temp = ""
	_download_active = false
	if not downloading.is_empty(): downloading.remove_at(0)
	label.text = message
	if ok: main_menu_ref._on_LoadPlaylists_Button_pressed()
	download_next()

func cancel_downloads() -> void:
	httpdownload.cancel_request()
	downloading.clear()
	if _installer != null: _installer.request_cancel()
	else: _finish_download(false, "Downloads cancelled; existing songs were not changed")

func _exit_tree() -> void:
	cancel_downloads()
	if _install_thread != null and _install_thread.is_started():
		_install_thread.wait_to_finish()
		_install_thread = null
	if not _download_temp.is_empty() and FileAccess.file_exists(_download_temp): DirAccess.remove_absolute(_download_temp)
'''
        return s
    edit('game/ui/BeatSaverPanel/BeatSaverPanel.gd',panel)
    def scene(s):
        marker='[ext_resource type="Script" path="res://switch_adapter/catalog_http.gd" id="99_transport"]\n\n'
        pos=s.index('[sub_resource'); s=s[:pos]+marker+s[pos:]
        return re.sub(r'(\[node name="(?:HTTPReq|HTTPDownload|CoverDownload|PreviewDownload)" )type="HTTPRequest"( parent="\."\])',r'\1type="Node"\2\nscript = ExtResource("99_transport")',s)
    edit('game/ui/BeatSaverPanel/BeatSaverPanel.tscn',scene)
    def sources(s):
        s=s.replace('@export var beat_sage_panel: BeatSagePanel','')
        for name in ['_show','_hide']:
            s=s.replace('func '+name+'() -> void:\n', 'func '+name+'() -> void:\n\tif has_meta("switch_canvas"):\n\t\tget_meta("switch_canvas").'+name+'()\n\t\treturn\n')
        start=s.index('\t# initialize items related to Beat Sage UI Dialog')
        end=s.index('\n# override hide()',start)
        s=s[:start]+'''\tbeat_sage_button.disabled = true
\tbeat_sage_button.tooltip_text = "BeatSage integration not yet restored; see functionality audit."
'''+s[end:]
        s=func(s,'_on_BeatSageButton_pressed','func _on_BeatSageButton_pressed() -> void:\n\tpass # Explicitly unavailable; no hidden service execution.')
        return s
    edit('game/ui/MapDownloadPanel/MapDownloadPanel.gd',sources)
    edit('game/ui/MapDownloadPanel/MapDownloadPanel.tscn',lambda s:s.replace('res://game/ui/BeatSageUI/beat_sage_icon.png','res://game/data/beepsaber_logo.png'))
