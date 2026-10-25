# Bounded timing diagnostics (0.3.19-timing1)

Historical timing1 behavior is described below. In `0.3.20-sync1`, writes move to
a bounded worker, the reference becomes z=-0.8 m, and direct score-component
rows are added. See `SONG-SYNCHRONIZATION.md` for current behavior and limits.

This build observes ordinary cube timing. It does **not** change the audio clock,
note movement, collision geometry, motion gates or scoring.

## Files

On Switch the existing custom user directory resolves to:

```
SD:/config/GodotNXProbe/OpenSaber/Diagnostics/timing-latest.jsonl
SD:/config/GodotNXProbe/OpenSaber/Diagnostics/timing-previous.jsonl
```

Each segment is at most 256 KiB. Rotation retains only these two timing segments,
independently of existing motion diagnostics. Song names, paths, accounts, raw
accelerometer and raw gyroscope samples are excluded. The previously disabled
high-volume motion capture is not enabled by this feature.

Events are queued in at most 64 KiB of RAM, limited to 64 rows/second, then written
and flushed once per second. Pause, results, menu return and normal exit flush the
queue. Collision callbacks do not write to the SD card. Opening/rotation and
bounded writes still run on the main thread; their own elapsed time is recorded
in subsequent status rows so their cost can be distinguished from other stalls.
Write errors disable diagnostics without rejecting input or changing gameplay.

HOME → close does not require a normal-exit callback: previous periodic writes
remain available. The final unflushed second may be lost, or the last line may be
incomplete if interrupted. No claim of crash-atomic persistence is made.

## Records

- `header`: version, session/run IDs, BPM, metadata song offset (observed, not
  applied), beat distance, explicit clock limitations and segment bounds. Every
  segment starts with its own header.
- `contact`: a visible cube passes the existing motion/speed/plane gates, before
  the original cut executes. `side == color` distinguishes correct-color cuts;
  passing collision gates alone does not mean correct color/direction.
- `rejected`: the actual pose, input-motion, tip-speed or degenerate-plane gate
  rejected a collision. Duplicate note/hand/reason combinations are suppressed
  in a bounded recent set. These are observations, not new gates.
- `reference`: a live cube crosses local z=0 during its original physics update.
- `miss`: the original miss callback fires, before recycling the cube.
- `status`: once/second clock, native audio counters, maximum frame time over
  the recent frame window, previous/maximum logger write time and blade state.
- `state`, `begin`, `end`: lifecycle markers. Each pooled cube spawn receives a
  distinct lifetime ID. Restarting a song creates a new run.
- `dropped`: explicitly counts rows discarded by memory/rate/row-size bounds.

Note events include chart beat/target seconds, playback-minus-target in ms,
actual note position, expected position from the engine playback clock, position
error and speed; both hands include controller/base/visible-tip/collision-tip/
previous-tip positions, prior saber physics delta and current gate flags.
These samples are taken at the callback's physics phase; they are not atomic
sensor+audio+GPU timestamps. No new raw sensor stream is collected.

Negative `delta_ms` means a contact occurs **before the chart target according to
engine playback**, positive means after. It does not measure what the user heard.
`position_error_z / speed` measures position lead relative to that engine clock;
it can reveal accumulated movement-clock disagreement. The current NX driver
does not implement output-latency reporting; a returned zero must not be treated
as zero physical latency. HDMI, Bluetooth, display and human timing are unmeasured.

## Analysis and validation

`python3 tools/analyze_timing.py <previous.jsonl> <latest.jsonl>` groups segments by
session/run, summarizes correct-color contact offsets by hand, wrong-color
contacts, misses, rejected gates and reference-plane position error, and reports
frame/logger time and dropped rows. It tolerates a truncated final line but
rejects corrupt interior lines. No calibration value is inferred automatically.

`game/tests/controls038/timing_diagnostics.gd` exercises the real start-map,
collision gate, accepted cut, reference crossing, miss and menu-close hooks;
checks unchanged observation-only clock/score, pooled lifetime IDs, rejection
deduplication, valid incremental JSONL, bounded memory/files/rotation and write
failure isolation. Host checks do not establish Switch SD timing or audio sync.
