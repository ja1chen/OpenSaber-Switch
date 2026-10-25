extends RefCounted
## One interpolated engine playback clock; physical output latency is unmeasured.
## Fixed spatial reference near the virtual blade, not a universal time offset.
const HIT_Z := -0.8
const MAX_MIX_EXTRAPOLATION_S := 0.05
var _seconds := 0.0

func reset() -> void:
	_seconds = 0.0

func advance(playback_s: float, since_mix_s: float, paused: bool, playing: bool) -> float:
	if paused or not playing or not is_finite(playback_s): return _seconds
	var interpolation := clampf(since_mix_s, 0.0, MAX_MIX_EXTRAPOLATION_S) if is_finite(since_mix_s) else 0.0
	_seconds = maxf(_seconds, maxf(0.0, playback_s + interpolation))
	return _seconds

func sample(player: AudioStreamPlayer) -> float:
	return advance(player.get_playback_position(), AudioServer.get_time_since_last_mix(), player.stream_paused, player.playing)

static func note_z(beat: float, bpm: float, seconds: float) -> float:
	return HIT_Z + (seconds * bpm / 60.0 - beat) * Constants.BEAT_DISTANCE

static func body_z(beat: float, bpm: float, seconds: float) -> float:
	return (seconds * bpm / 60.0 - beat) * Constants.BEAT_DISTANCE

static func beat_accuracy(z: float) -> float:
	return clampf((1.0 - absf(z - HIT_Z)) / 0.5, 0.0, 1.0)
