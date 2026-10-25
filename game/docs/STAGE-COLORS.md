# V3 stage colors (0.3.21-stage2)

`game/adapter/stage_colors.gd` compiles V3 lightColorEventBoxGroups into
bounded beat tracks for the existing 13 square rings and five lighting channels.
The integration uses the gameplay audio beat, including AudioData clock conversion
when V4 metadata references a V3 lightshow. Pause/seek sample the same tracks.

Supported projection: group/box/event offsets, deterministic index filters,
wave/step beat and brightness distributions, brightness distribution easing,
primary/secondary/white colors, previous-color references, instantaneous changes,
linear transitions and extend/hold events. Ring colors use the game's current
left/right palette. Tracks are limited to 100,000 expanded keys. Empty source
channels do not replace ambient lighting. Source inputs are not rewritten.

Color groups follow selected rotation groups where available. Active source
emitters are preferred over dormant emitters. The original dark-gray ring
housing remains visible when authored light intensity is zero; sampled light
color is added to that housing using the existing unshaded material variant.
No new emission/bloom shader variant or native engine modification is introduced.
Existing basic-event channels take priority over projected channel colors, and
legacy type-8 events retain control over ring rotation. The events setting still
disables this stage animation. Repeat/new map/menu return restore the original
material objects and clear track/color caches, as well as the owned rotation Tween.

This adapts a fixed stage rather than importing EDMEnvironment geometry or
native emitter/chunk layouts. Authored rotation timing and stops are preserved;
there is no generated continuous spin. Strobes use an approximate beat-domain
projection. Color-boost palette events, translations, direct V4 event boxes and
late-format strobe fade fields are not rendered. The supplied Shut Up And Dance
chart has seven color-boost events, so this is not an exact recreation of its
original environment. No per-song path/title special case is used.

Validation: 22 host RESULT groups (including stage_colors and safe_song_install),
five supplied V3.0/V3.1 difficulties replayed at 60 Hz across 196.875 seconds,
and 180 desktop OpenGL frames at beats 112–124.8. Foreground ring motion changes
from 21.33/13.70 seconds to 114.12/96.52 seconds. Ring geometry visibility is
measured separately from authored light intensity; retaining gray housing does
not mean the source lights are on. Desktop checks are not Switch GPU/performance
acceptance. Private chart JSON/audio is excluded from the PCK and source fixtures.

Format reference: https://bsmg.wiki/mapping/map-format/lightshow.html
