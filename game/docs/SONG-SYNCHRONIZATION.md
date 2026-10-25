# Song synchronization candidate 0.3.20-sync1

Device timing1 evidence is summarized in
`evidence/TIMING1-DEVICE-ANALYSIS.json`. Raw user logs and charts remain private in
ignored build storage. The observed virtual blade tip median was z=-0.867 m and
ordinary note contact median z=-0.773 m, while the inherited beat/score reference
was z=0. A tempo-independent spatial correction is used instead of a universal
130 ms time offset.

## Geometry and clock

`switch_adapter/song_timing.gd` defines a fixed blade target at z=-0.8 m. Notes,
bombs, chain slices and arc endpoints share that target; ordinary note timing
score uses distance from the same plane. The original 50-point timing range,
direction and center formulas, motion gates and multiplier rules are retained.
No new scoring component is introduced. Walls retain the player-body plane z=0
and their original depth and collision geometry. Cuttable culling/collision-enable
distances remain relative to the blade target.

One clock is sampled per playing physics tick: engine playback position plus
time since the last mix, bounded to 50 ms of extrapolation and held monotonic.
Pause/stop freeze the clock; each start/repeat explicitly resets it after loading.
The existing audio restart gate runs before sampling/spawning. The NX driver
still does not report physical output latency; this is not acoustic calibration.

World z positions are recomputed from chart target time and the shared clock,
including wall depth and arc spawn origin, instead of accumulating frame deltas.
Processing order is pose (-90), game clock/spawn (-80), cuttables/walls (-60),
then the original saber/sweep processing (0). Stage events use the same chart
beat as note spawning. Arcs read the cached physics clock on render frames.

## Background diagnostics

Timing batches are handed to a worker thread. File opening, rotation, writes,
flushes and close all occur there; ordinary polling collects only completed
jobs. One in-flight batch and one pending queue are bounded to approximately
64 KiB each; rate and two 256 KiB file limits remain. Slow workers cannot grow
the backlog without limit. Pause/result transitions enqueue flush/close without
waiting. Song loading, explicit exit and destruction drain pending work so a
thread is not orphaned or a previous song relabeled as the next run.

Worker I/O duration, main-thread dispatch duration and writer thread ID are
recorded separately. `score` rows directly record the existing timing/direction/
center/base/awarded points, referring to the preceding contact's note lifetime ID
without duplicating its pose. A lost or dropped score row does not change scoring.

## V4 lightshow bounds and library checks

Two real independent V4 lightshows (about 1.49 and 2.75 MB; approximately 268,408
and 504,606 values) exceeded the old 250,000-element generic limit. Independent
lightshows now get a finite 1,000,000 structural-element preparse budget while
the 8 MiB byte and 48-level depth bounds remain. Known, currently unrendered
lighting arrays are released immediately after parsing. Remaining data keeps
the 250,000-value validation limit. Playable basic events, their indexed tables,
custom data/mod requirements and the event-box compatibility warning survive.
Installer and runtime use the same policy; gameplay/AudioData/metadata limits
and 100,000 expanded-chain-object budget are not relaxed.

The full JSON tree is temporarily allocated before compaction, so this is not a
streaming parser or a guarantee against every low-memory condition. Host peak
allocator measurements are retained in ignored validation logs; they are not
measurements of free Switch heap. Unsupported event-box choreography is still
not rendered. No source song files are modified.

The audited configured SD library contained 23 song folders (7 V4, 16 V2 metadata),
all parseable; replaying those metadata files through the actual menu yielded
26 entries including 3 bundled songs. This is a host replay, not a reading of
the device's current list pixels or proof about songs stored elsewhere.
`SONG_LIBRARY` now reports actual scan acceptance counts at startup.

## Validation boundaries

Regression tests exercise actual blade/box ray intersections at the old and new
beat planes, pause/restart, stall/catch-up, different BPMs, notes/bombs/walls/arcs,
and a deliberately blocked log worker. Existing V3/V4, motion, scoring guards,
UI and installer regressions remain required. Desktop collision/clock proofs do
not establish physical audio/display/input latency or Switch SD performance.
