# V4 map support (0.3.15-v4)

The canonical adapter `game/adapter/beatmap_v4.gd` converts metadata and gameplay
in memory; downloaded files remain byte-for-byte unchanged. `compose.py` connects
it to the pinned Map/MapInfo/DifficultyInfo classes. No upstream checkout changes,
branch merges, native engine changes or new modules are required.

Supported:
- Info.dat 4.0.0 / 4.0.1: title, authors, main song audio (never confused with a
  separate preview), cover, preview timing, difficulty labels/ranks and NJS fields.
- Standard, OneSaber, NoArrows and Lawless difficulty entries. Nonplayable and
  rotation characteristics are omitted; a mixed song retains supported entries.
- Gameplay 4.0.0 and 4.1.0 without dynamic NJS: indexed color notes, bombs, walls,
  arcs and chains. Omitted zero indices are decoded correctly. Indices are checked
  before use; failed loads clear all previous object/event stacks.
- AudioData 4.0.0: contiguous, ordered `bpmData` sample/beat regions. Binary search
  maps beats to the existing constant-rate runtime clock; walls map both ends,
  arcs both endpoints, every chain slice independently, and lights use the same transform. Source BPM and
  source dictionaries are never mutated. Without an audio-data reference, the
  declared Info BPM is used as a constant tempo.
- V4 metadata referencing V2/V3 gameplay uses that gameplay's embedded lights and
  the V4 AudioData clock. V2/V3 songs otherwise retain the existing code path.
- Independent Lightshow 4.0.0 `basicEvents` and `basicEventsData` feed the original
  five light channels/ring/laser event driver. Equal-time ordering is preserved.
- Installer validation covers AudioData/lightshow/preview references and their
  bounded JSON, indices, tempo regions and required mods before atomic commit.

Boundaries:
- Event-box groups, color boost, official environment replication, official color
  schemes, LUFS automation, dynamic NJS and rotation lanes are not implemented.
  Event boxes/boost log a warning; unassigned lighting channels retain stage
  ambience. Dynamic NJS and nonzero rotation lanes fail explicitly instead of
  silently placing objects incorrectly. Required mods are rejected.
- Arrival times are preserved through tempo changes. The original game's fixed
  lookahead/movement model remains in use; it does not reproduce official jump
  trajectories or change the established Switch scoring and input behavior.
- These are desktop/source/package guarantees until tested on Switch hardware.

References:
- BSMG format specification: https://bsmg.wiki/mapping/map-format/
- OpenSaberPlus indexed conversion approach (MIT):
  https://github.com/arpruss/OpenSaberPlus/tree/godot-4-port/game
- Its known `bmp` typo is deliberately not carried over:
  https://github.com/arpruss/OpenSaberPlus/pull/5

OpenSaberPlus MAIN CODE notice: MIT License, Copyright (c) 2020-25 Holger Dammertz
and Alexander Pruss. Its complete MIT notice is included in
`game/licenses/OpenSaberPlus-MIT.txt` for attribution of the referenced approach.
