extends Node
# Compatibility only. No plugin, network listener, upload or per-event disk IO.
class LocalWatch:
	extends RefCounted
	var enabled := true
	var _start := 0
	var total_intervals := 0
	var ellapsed_duration := 0
	func start() -> void: _start = Time.get_ticks_usec()
	func stop() -> void:
		ellapsed_duration += Time.get_ticks_usec() - _start
		total_intervals += 1
	func mean() -> float: return float(ellapsed_duration) / max(1,total_intervals)
	func reset() -> void:
		total_intervals = 0
		ellapsed_duration = 0
	func print_stats() -> void: pass
func create(_name: String, _count: int = 10, _wrap: bool = false) -> LocalWatch:
	return LocalWatch.new()
