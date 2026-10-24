# Current build notes: 0.3.8-controls

Previous root BUILD.md records the historical 0.3.2 native rebuild. Current canonical files are adapter/ and tools/compose.py; compose into a fresh directory, never edit the fixed upstream or generated project.

Pinned host: official Godot 4.8-dev7 c971f93e7. Native program reuses frozen 0.3.4-audio1, SHA256 f73ed63b78cab30003117f082759b08b61707e0a50b32d1ed6cbfea7cb9f5132. No new modules required.

packaging/package_controls038.py takes the archived 0.3.7-titles NRO, a freshly composed directory, and a new output directory. It verifies baseline hashes, changes five scripts, adds the acceleration module, removes the old mode menu, leaves all other packed resources unchanged, and checks the assembled native program and embedded PCK. The baseline NRO is an external release input, not duplicated in this compact source archive.

Run tests/controls038 scripts against the actual embedded PCK with an empty host project directory. input_flow, ui_font, accel_game, arm_integration (--wide --dynamic), particle_lifecycle and dependency_delta have final logs in evidence038. render.gd additionally needs a desktop OpenGL display. These use an official desktop host, synthetic sensor snapshots and original game scenes, not a Switch emulator. Native audio/device behavior is not verified by these tests.

The delivered split archive merger is in packaging/delivery. MERGE-TEST records valid/repeated assembly, missing and corrupt part rejection, full archive identity and unchanged inputs. It ran on cloud Linux Bash; macOS was not executed. The program itself is never run by the merge script.
