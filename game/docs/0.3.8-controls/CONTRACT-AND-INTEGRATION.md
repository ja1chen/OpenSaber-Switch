# Experimental acceleration-assisted height: contract and limits

## Implemented outcome

The module adds a real accelerometer-driven, short-window vertical offset. It does not reconstruct global 3D position, shoulder location, elapsed travel distance or independent joint motion. There is no note/beatmap input and no automatic hit decision. Entering the mode never requires the player to hold still, calibrate or wait before playing. In the absence of a plausible natural reference, extra offset is zero and ordinary orientation control remains usable.

## Exact available producer

Reviewed `saber-native-audit/base-overlay/platform/nx/nx_motion.cpp` and `nx_motion_core.h`. The native driver reads one latest `HidSixAxisSensorState` into a cache. It preserves `accel_native`, `gyro_native`, `direction_raw9`, raw `direction`, `sampling_number`, `delta_time_native`, connected/valid/age and generation state. It also exposes at-rest and fusion diagnostics, but those diagnostics are polled on a slower cadence (1000ms), so an at-rest flag is not a per-sample stationary truth.

The native `direction` is constructed from the nine row-major values using Godot's nine-scalar Basis constructor. This identifies storage, not whether the matrix maps device to world or world to device. The existing mapped gameplay pose is session-relative and MUST NOT be substituted for an absolute gravity transform. This module only uses rotation-angle magnitude between raw matrices. That magnitude is invariant under transposing both matrices and under a fixed common coordinate convention.

The native engine already provides enough data for this conservative mode. No native rebuild is required for it. Only one latest sample is exposed, so this cannot reconstruct all intermediate 200Hz sensor impulses at a 30/60Hz consumer rate. A future higher-quality inertial mode would need timestamped sample batches, not guessed missing acceleration.

## Primary-source findings and unresolved details

- libnx's public [HidSixAxisSensorState declaration](https://switchbrew.github.io/libnx/structHidSixAxisSensorState.html) and [implementation](https://github.com/switchbrew/libnx/blob/master/nx/source/services/hid.c) establish the available fields and shared-memory reader. Public comments label DeltaTime, Acceleration and Direction but do not establish an SI conversion or matrix semantic contract.
- The upstream [switch-examples sixaxis sample](https://github.com/switchbrew/switch-examples/blob/master/hid/sixaxis/source/main.c) prints native acceleration directly and displays direction columns as rows. This is evidence of layout usage, not proof that one may multiply the raw matrix by acceleration to remove world gravity.
- The original [Joy-Con IMU reverse-engineering notes](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/imu_sensor_notes.md) document calibrated raw acceleration in G, gyro in revolutions/s internally, and physical left/right sensor-axis differences. That is strong evidence for the device's raw protocol, not direct proof of Horizon's final per-style coordinate handling.
- The upstream [SDL Switch HID driver](https://github.com/libsdl-org/SDL/blob/main/src/joystick/hidapi/SDL_hidapi_switch.c) converts calibrated acceleration with standard gravity and applies right-Joy-Con axis flips. SDL uses raw HID and defines its own cross-device axes, so copying its signs into Horizon output could double-correct them.
- No real raw Joy-Con sampling archive was available in this task. DeltaTime's actual unit and relationship to successive consumed samples, the raw direction world convention, and Horizon's left/right transforms remain unverified. The implementation avoids depending on them instead of declaring them verified. It does not consume `delta_time_native` as seconds.

## Why this smaller projection is usable without guessing those details

A short, naturally stable sequence estimates a sensor-frame vector g0 and its magnitude. With the sensor close to that orientation, `(accel dot normalized(g0) / length(g0) - 1) * 9.80665` estimates vertical acceleration. A common sensor-axis rotation/reflection, overall sign convention or constant unit multiplier affects both accel and g0 and cancels in this expression. Horizontal acceleration perpendicular to g0 is not converted to height.

This still assumes that the natural reference predominantly represents support against gravity and that motion begins near zero velocity. Stable readings cannot prove physical rest: constant velocity is unobservable, and smooth sustained acceleration can be mistaken for gravity. A 1.1g false reference is explicitly exercised in tests; the result is bounded, not claimed correct. The reference mechanism is a convenience hypothesis, never a calibration certificate or centimeter-accuracy promise.

Only relative raw attitude changes below 8 degrees are accepted for integration. Pure tilt inside that cone causes at most about 0.096m/s2 of ideal gravity-projection leakage, below the 0.35m/s2 deadzone. Larger rotation cancels integration and forces the next reference to form naturally. Rotation about a distant shoulder/elbow can create real sensor acceleration; this mode does not uniquely identify its source. Bias, sensor fusion latency, varying samples, rumble and sample loss remain real-device validation items.

## API

`sample(side: String, raw: Dictionary, revision: int, ready: bool, now_ms: int, enabled: bool) -> Dictionary`

Required raw fields: `valid` bool, `accel_native` Vector3, raw `direction` Basis, positive integer `sampling_number`, nonnegative integer `generation`, integer `age_ms` in [0,60]. Preserve the actual selected hand/stream; never mirror a combined controller or invent a sample. Supply the existing per-hand revision and a monotonically increasing consumer timestamp in milliseconds. Native metadata and raw ticks should remain available for diagnostics, but are not trusted unit conversions.

Output: `valid`, `armed`, `offset`, `status`, `reset_history`, `new_sample`, `linear_accel_mps2`. `offset` is a parent-coordinate Vector3 with only Y nonzero. `armed` means a local reference hypothesis exists, not verified world tracking. Status values include waiting_reference, ready, active, rotation_window, decay, disabled and bad_sample.

Do not equate auxiliary `valid` or `armed` with whole-saber readiness. Missing auxiliary data means zero additional displacement, not frozen orientation or inability to hit normally. Clear sweep history on reset edges; continuous bad_sample frames stop repeating the reset flag. All good samples during waiting_reference likewise do not continually reset the saber.

Duplicate sample numbers are held and never integrated or counted toward reference stability. After invalidation, a per-hand high-water mark survives integration-state cleanup: the same or older number cannot revive under the same generation/revision, even if a producer incorrectly keeps age_ms at zero. Only a higher sample number or explicit epoch change allows clean rebuilding. Number rollback and consumer time reversal fail closed. More than 50ms between consumed fresh samples rebuilds the reference without integrating that gap. More than 60ms of repeated samples or raw age invalidates the auxiliary state. Current consumer intervals are only an approximation to the consumed sample span, not a claim of full-rate IMU timestamps.

## Bounds and behavior

- Natural reference: at least 0.20 seconds and five fresh samples, low angular speed and bounded vector/attitude variation. Bootstrap plausible magnitude supports G-like [0.85,1.15] or SI-like [8.5,11.5] values; larger shocks cannot become reference. Actual scale comes from the live reference, not the native `accel_g` alias.
- Relative orientation cone: 8 degrees. Deadzone 0.35m/s2; acceleration limited to 6m/s2.
- Integration window: at most 0.25 seconds; velocity at most 0.6m/s; extra height at most +/-8cm. Continued sustained acceleration cannot open repeated windows without a new plausible natural reference.
- End of window: zero velocity, hold accumulated height up to 0.30 seconds, then exponential return with 0.25-second time constant. This is deliberately temporary control assistance, not sustained tracking of a raised hand.
- Mode/revision/generation changes and explicit reset clear velocity, reference, window and height. These jumps are non-scoring discontinuities requiring consumer sweep reset.

Use the rotation-only cut eligibility guard for this assisted mode, retaining the actual local sword-tip offset. Height integration, hold and spring return must not satisfy a swing threshold alone. Actual rendering, collision sweep, arrow direction and cut plane must still use the same final blade trajectory. Do not re-enable virtual travel-distance score rewards. Pure translation can set up a height change, but without a qualifying rotational swing it does not itself award a cut under this conservative rule.

## Verification

`tests/test_accel_height_assist.gd` passes 834 checks on the pinned official Godot 4.8-dev7 headless host under the offline network guard. Log: `tests/pinned-host.log`. The tests use explicitly synthetic inputs and do not masquerade as captured Joy-Con samples.

Coverage includes signed vertical impulses at unchanged orientation, axis/sign/scale invariance, constant bias, small reference error, raw-vs-transposed pure rotations, startup motion, duplicate/corrupt/stale/gapped/rollback samples, generation/mode/recenter transitions, false-reference bounds, 2g bootstrap rejection, and constant-acceleration 200ms pulses at approximately 30/60/100Hz yielding matching 0.0322266m height. Cloud mathematical consistency does not establish real device accuracy or collision integration behavior.

## Minimal optional device diagnostic (not implemented here)

If the experimental mode is ineffective or unstable, collect a bounded in-memory ring buffer (for example 10 seconds) during ordinary play: hand/stream/generation/revision, sample number, monotonic consumer time, native delta, age, raw acceleration, raw direction 9 components, gyro, diagnostic flags, reference magnitude/status and output height. Never require a stationary pose or manual calibration to start gameplay. Avoid automatic uploads; export a small diagnostic only on explicit user request, without unrelated identifiers or private paths.

The missing evidence is: actual per-hand magnitude distribution, sensor-to-consumer timing and dropped sample count, stability of raw gravity under natural rotation, and whether natural references form during normal use. This would validate the conservative mode empirically and determine whether full world-frame acceleration is worth adding. It does not require changing security settings or modifying the user's device remotely.
