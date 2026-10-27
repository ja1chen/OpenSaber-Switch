extends RefCounted
## Bounded one-second summaries; native phases are overlapping CPU wall times,
## not GPU execution or physical motion-to-photon latency.
const BINS := 128
var _hist := PackedInt64Array()
var _count := 0
var _sum := 0.0
var _max := 0.0
var _elapsed := 0.0
var _native_previous := {}
var _phase := "unknown"

func _init() -> void: _hist.resize(BINS)

func observe_frame(seconds: float, phase: String = "unknown") -> bool:
	if phase!=_phase:
		_phase=phase
		_hist.fill(0);_count=0;_sum=0.0;_max=0.0;_elapsed=0.0
		_native_previous.clear()
		return false # The transition frame includes work from both states.
	if not is_finite(seconds) or seconds<0: return false
	var ms := seconds*1000.0
	_hist[mini(int(ms),BINS-1)]+=1
	_count+=1;_sum+=ms;_max=maxf(_max,ms);_elapsed+=seconds
	return _elapsed>=1.0

func _percentile(q: float) -> float:
	var target := maxi(1,ceili(_count*q))
	var total := 0
	for i in range(BINS):
		total+=_hist[i]
		if total>=target: return float(i+1) if i<BINS-1 else _max
	return 0.0

func take(native: Dictionary, motion: Dictionary) -> Dictionary:
	var phases := {}
	var interval_complete := not _native_previous.is_empty() and not native.is_empty()
	for key: String in native:
		var current: Dictionary = native[key]
		var previous: Dictionary = _native_previous.get(key,current)
		var count := maxi(0,int(current.get("count",0))-int(previous.get("count",0)))
		var usec := maxi(0,int(current.get("total_us",0))-int(previous.get("total_us",0)))
		phases[key]={"count":count,"total_us":usec,"mean_us":float(usec)/count if count>0 else 0.0,
			"max_us_cumulative":current.get("max_us_cumulative",0)}
	_native_previous=native.duplicate(true)
	var result := {"kind":"performance","t_ms":Time.get_ticks_msec(),"phase":_phase,
		"frames":_count,"frame_mean_ms":_sum/_count if _count>0 else 0.0,"frame_max_ms":_max,
		"frame_p50_upper_ms":_percentile(0.5),"frame_p95_upper_ms":_percentile(0.95),"frame_p99_upper_ms":_percentile(0.99),
		"native_phases":phases,"motion":motion,"physics_hz":Engine.physics_ticks_per_second,"fps_limit":Engine.max_fps,
		"vsync_mode":DisplayServer.window_get_vsync_mode(),"native_interval_complete":interval_complete}
	_hist.fill(0);_count=0;_sum=0.0;_max=0.0;_elapsed=0.0
	return result
