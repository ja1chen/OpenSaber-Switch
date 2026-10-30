extends RefCounted
## The upstream fixed <0.5s observation window can be missed by a slow first
## rendered frame. Accept a reset clock consistent with elapsed wall time while
## rejecting a stale playback position far ahead of the new play(0) request.
static func ready(playback_seconds: float, elapsed_msec: int) -> bool:
	return is_finite(playback_seconds) and playback_seconds >= 0.0 and elapsed_msec >= 0 and playback_seconds <= float(elapsed_msec) * 0.001 + 0.25
