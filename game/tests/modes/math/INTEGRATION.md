# Bounded shoulder offset

This isolated module is a comfort mapping, not measured translation. It reads only the mapped orientation and does not know notes, accelerometers, scores or scene nodes.

## Contract

`sample(side, orientation, revision, ready, dt, enabled)` returns `valid`, `offset` and `reset_history`. Valid sides are left/right. Orientation is the same proper basis used for the original virtual arm, whose +Y axis is the blade longitudinal axis. Offsets are in that arm's parent coordinates. The output is added once to shoulder, elbow and hand (and thus the entire saber), before the existing body offset. Do not also rotate this offset by the controller basis.

Disabled mode yields exactly zero. The first sample, revision changes, enable/disable changes, explicit reset, recovery from invalid data and intervals above 100ms invalidate sweep history. Invalid input returns zero and invalid status. Zero, negative and nonfinite dt are rejected. On discontinuity the output seeds the current target immediately; the caller must clear all sweep history before re-enabling hits. Returning `reset_history` does not itself perform that clearing.

The first comparison release is dynamic shoulder height only: horizontal compensation is disabled (MAX_X=0), vertical adjustment is bounded at 8cm, with no depth adjustment, 30ms response time and 0.6m/s continuous speed limit. Speed limits do not apply to reset snaps, which are explicitly non-scoring. The fixed-target analytic filter gives equal results across subdivisions of time. Time-varying sampled targets can still differ slightly between frame rates, as with any sampled control.

Preserve original arm baseline and original elbow parameters for comparison. A pure twist around local +Y cannot change this shoulder target. Two hands have independent state.

## Scoring integration requirement

The module must never set input_motion or award a cut. Existing input_motion guards have a very low angular threshold and final sword-tip velocity includes the synthetic shoulder/body translation. Thus they alone cannot guarantee that a smoothing tail plus tiny rotation will not score.

Before accepting a hit, additionally calculate rotational-only sword-tip velocity using the previous and current valid mapped controller bases, with one fixed local grip-to-tip vector for both endpoints. For example, transform the current grip-to-tip vector back through the current controller basis to obtain r, then compare current_basis*r against previous_basis*r, dividing by dt. This excludes shoulder/body translation and blade-extension animation from the qualifying speed. Preserve the existing small input-motion guard too. A starting threshold of 0.20m/s is conservative but requires baseline comparison; it is not a physically calibrated Joy-Con speed measurement.

Continue to derive rendered blade, collision sweeps, cut direction and cut plane from the same final virtual blade transform, not from this eligibility-only velocity. Preserve the existing virtual-arm real-travel-score exclusion. No pose, shoulder offset or animation state can directly claim a successful cut.

On mode switch/recenter/disconnect/pause-resume/stall, clear the rotational guard basis, previous tip and every sweep-ray position. Mark invalid until the existing rearm-frame policy succeeds. Check update order so guard pose, displayed tip, collision rays and dt belong to the same physics frame.

## Verification

The isolated test suite passed 1985 checks under official Godot 4.6.3 headless. It covers baseline zero, limits, left/right independence, twist invariance, invalid inputs, reset reasons, speed bounds, fixed-target 30/60/120Hz parity, uneven dt and long held-pose stability. `tests/host-4.6.3.log` records that run. The first launch lacked writable user-data directories and failed before test startup; rerunning with user-data/cache/config inside this test workspace succeeded.

This does not verify the pinned runtime, bridge integration, actual collision ordering, Joy-Con data, frame rate or human comfort. Those remain owner integration and device tests. No accelerometer module or unverified position estimator was added.

## Rotation-only cut eligibility module

`rotation_only_cut_guard.gd` exposes static `sample(current, previous, local_tip, dt, discontinuity)` returning `valid`, `allowed`, `speed`. Use only in assisted modes; the baseline retains its original gate. Threshold is 0.20m/s. Invalid bases/vectors, dt outside (0, 0.1] and discontinuities fail closed. Callers must maintain/reset the previous basis themselves and combine `allowed` with existing readiness, input-motion, collision, time and score checks.

`tests/test_rotation_only_cut_guard.gd` passed 227 checks under Godot 4.6.3 headless (`tests/rotation-guard-host-4.6.3.log`). It tests actual local offsets, twist with and without tip movement, invalid values, reset exclusion, microturn exclusion, exact chord thresholds, arbitrary common coordinate frames and 30/60/120Hz agreement. Pure longitudinal roll with an on-axis tip cannot qualify; a real off-axis saber setting can produce real rotational tip travel and is correctly evaluated rather than categorically blocked.

## Final parameter choice

Owner-reported original collision-ray comparison: the X=3cm/Y=8cm candidate achieved 18/24 short swings versus baseline 22/24. X=0/Y=8cm achieved 22/24 short and 24/24 wide swings with 101 protection checks passing; X=1.5cm/Y=4cm also achieved 22/24 short swings. Therefore this isolated module now disables horizontal compensation and retains vertical 8cm, 30ms and 0.6m/s. Those integration results are owner-reported, not rerun by this module worker; they are not Switch hardware evidence.
