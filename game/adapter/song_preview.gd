extends Node
## External previews are decoded off the scene/audio threads. Never seek compressed
## audio to a metadata offset: some valid Ogg page boundaries trigger costly rewinds.
const AudioLoader = preload("res://switch_adapter/audio_loader.gd")
const MAX_SECONDS := 20.0
const CHUNK := 4096
const CACHE_BYTES := 8 * 1024 * 1024
var menu
var _thread: Thread
var _mutex := Mutex.new()
var _generation := 0
var _pending: Dictionary = {}
var _cache: Dictionary = {}
var _order: Array[String] = []
var _cache_bytes := 0
var completed := 0
var cancelled := 0
var cache_hits := 0
func configure(owner_menu) -> void:
	menu = owner_menu
func _cancelled(ticket: int) -> bool:
	_mutex.lock();var stale := ticket != _generation;_mutex.unlock()
	return stale
func cancel() -> void:
	_mutex.lock();_generation += 1;_mutex.unlock()
	_pending.clear()
func request(path: String, offset: float, duration: float) -> void:
	cancel()
	if not is_finite(offset) or not is_finite(duration): return
	offset = maxf(0.0, offset)
	duration = clampf(duration, 0.1, MAX_SECONDS)
	var key := path+"|"+str(FileAccess.get_modified_time(path))+"|"+str(offset)+"|"+str(duration)
	if _cache.has(key):
		cache_hits += 1
		_order.erase(key);_order.append(key)
		_apply(_cache[key])
		return
	_pending = {"path":path,"offset":offset,"duration":duration,"key":key,"ticket":_generation}
func _apply(clip: AudioStreamWAV) -> void:
	if not menu._preview_menu_visible() or not menu._startup_preview_ready: return
	menu.song_preview.stream = clip
	menu.song_preview.volume_db = -12.0
	menu.song_preview.play(0.0)
	menu.get_node("song_prev/stop_prev").start(maxf(0.1, clip.get_length()))
func _process(_delta: float) -> void:
	if not is_instance_valid(menu): return
	var visible: bool = menu._preview_menu_visible()
	if not visible and (not _pending.is_empty() or _thread != null): cancel()
	if _thread != null and not _thread.is_alive():
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		if not result.is_empty() and not _cancelled(result.ticket):
			var clip: AudioStreamWAV = result.clip
			var size := clip.data.size()
			while not _order.is_empty() and (_cache_bytes+size > CACHE_BYTES or _order.size() >= 2):
				var oldest: String = _order.pop_front()
				_cache_bytes -= _cache[oldest].data.size();_cache.erase(oldest)
			if size <= CACHE_BYTES:
				_cache[result.key] = clip;_order.append(result.key);_cache_bytes += size
			completed += 1
			_apply(clip)
		else: cancelled += 1
	if _thread == null and not _pending.is_empty() and visible:
		var job := _pending.duplicate();_pending.clear()
		_thread = Thread.new()
		if _thread.start(_decode.bind(job)) != OK: _thread = null
func _decode(job: Dictionary) -> Dictionary:
	var source := AudioLoader.load_song(job.path)
	if source == null or _cancelled(job.ticket): return {}
	var playback := source.instantiate_playback()
	if playback == null: return {}
	var rate := AudioServer.get_mix_rate()
	var offset: float = job.offset
	if offset >= source.get_length(): offset = 0.0 # Same wrap rule as existing preview.
	var skip := int(offset*rate)
	var remaining := int(job.duration*rate)
	var pcm := PackedByteArray()
	playback.start(0.0)
	while skip > 0 and not _cancelled(job.ticket):
		var frames := playback.mix_audio(1.0, mini(CHUNK, skip))
		if frames.is_empty(): break
		skip -= frames.size()
	if skip == 0:
		while remaining > 0 and not _cancelled(job.ticket):
			var frames := playback.mix_audio(1.0, mini(CHUNK, remaining))
			if frames.is_empty(): break
			pcm.append_array(frames.to_byte_array());remaining -= frames.size()
	playback.stop()
	if pcm.is_empty() or _cancelled(job.ticket): return {}
	# Native WAV import converts bounded float stereo frames to PCM16 without
	# a per-sample GDScript loop. No file is written and no full song is retained.
	var wav := PackedByteArray();wav.resize(44)
	wav.encode_u32(0,0x46464952);wav.encode_u32(4,36+pcm.size());wav.encode_u32(8,0x45564157)
	wav.encode_u32(12,0x20746d66);wav.encode_u32(16,16);wav.encode_u16(20,3);wav.encode_u16(22,2)
	wav.encode_u32(24,rate);wav.encode_u32(28,rate*8);wav.encode_u16(32,8);wav.encode_u16(34,32)
	wav.encode_u32(36,0x61746164);wav.encode_u32(40,pcm.size());wav.append_array(pcm)
	var clip := AudioStreamWAV.load_from_buffer(wav)
	if clip == null or _cancelled(job.ticket): return {}
	return {"ticket":job.ticket,"key":job.key,"clip":clip}
func _exit_tree() -> void:
	cancel()
	if _thread != null: _thread.wait_to_finish();_thread = null
