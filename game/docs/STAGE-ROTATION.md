# Stage rotation (0.3.16-stage1)

`stage_rotation.gd` compiles V3 `lightRotationEventBoxGroups` into bounded angle
tracks. Map keeps the compiled data outside the note/event stacks. Playing feeds
the same audio beat used for note timing into EventDriver; playback pause and
backward seeks therefore do not accumulate wall-clock rotation drift.

The V3 path handles group/box/event beat offsets, wave/step beat and angle
distributions, division/step filters, reversed order, deterministic random/limit
selection, axis inversion, extend keys, rotation direction, loops and easing.
V4 metadata that references V3 gameplay also uses AudioData's time mapping for
these tracks. Direct V4 rotation-event boxes remain outside this change.

This is a projection onto the existing 13 square rings, not an import of official
Beat Saber environments. Source groups are sampled across those rings; each
sampled emitter's most expressive source axis is projected onto the ring plane.
Filters/distributions use the fixed stage's emitter topology; official group
sizes and chunk layouts are not reproduced. Source X/Y rotations do not turn our
square rings edge-on. Event-box colors and translations remain unsupported.

If a map has legacy type-8 ring events, its existing pulse choreography takes
priority. Missing motion data does not cause a made-up continuous spin.

Every new map/repeat kills the owned ring Tween, resets direction/speed, stops
the old ring position animation, restores all initial ring bases/positions and
resets laser animation speeds. Consecutive type-8 events cancel the prior Tween
before starting a new one. Returning to the main menu clears the same state.
The events setting is respected by both rotation paths.

Validation: `game/tests/controls038/stage_rotation.gd`, plus optional
`--fixtures=...` for private JSON-only V3 regression data. No user maps, audio or
logs enter the PCK or source fixtures. Host checks are not Switch GPU acceptance.

Specification: https://bsmg.wiki/mapping/map-format/lightshow.html
