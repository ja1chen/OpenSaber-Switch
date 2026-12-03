# OpenSaber Switch

[简体中文](README.zh-CN.md) | [Third-party notices](THIRD_PARTY_NOTICES.md)

OpenSaber Switch is a Nintendo Switch homebrew adaptation of [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber), with Joy-Con motion controls and optional iPhone head and hand tracking through Saber Cam. It builds on the upstream rhythm game, Godot NX and Mesa Switch. This repository maintains the Switch integration, controller and camera input, TV interface, and reproducible build recipes; it does not implement the underlying game engine or graphics driver from scratch.

## Upstream foundations and project contributions

| Foundation | Provided upstream | Maintained in this repository |
| --- | --- | --- |
| [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber) | Game scenes, map loading, core scoring and retained game assets. | Source selection and compatibility patches, Switch UI/navigation, song management and format support, and motion-input integration. |
| [Godot NX](https://github.com/Decryptu/godot), based on [Godot](https://github.com/godotengine/godot) | Engine and Nintendo Switch platform port. | Native overlay, `NXMotion` bridge, required module configuration and build integration. |
| [Mesa Switch](https://github.com/danfromtico/mesa-switch) | Graphics implementation and Switch support. | Pinned Mesa 26 build recipes, declared patches and engine linkage. |
| Apple system frameworks and [SDL](https://github.com/libsdl-org/SDL) | Apple camera/vision/network APIs; SDL controller access for the Mac helper. | Saber Cam, project-owned tracking code, network protocol, sender-side smoothing and distance compensation, and game-coordinate mapping. |
| Fonts and media | Noto and Roboto fonts, plus retained upstream game resources under their applicable terms. | Three original songs and charts; source and license records are maintained separately from code licensing. |

The three `third_party/` submodules are pinned dependencies. Project patches live outside them; generated projects are assembled from selected upstream files and local overlays. OpenSaberPlus is credited for its V4 conversion approach, not used as a runtime dependency. See [Build architecture](docs/BUILD-ARCHITECTURE.md) and [Third-party notices](THIRD_PARTY_NOTICES.md) for source boundaries and licensing limits. This is an independent homebrew project, not an official Nintendo product or an endorsement by upstream authors.

## Differences from upstream

- **Switch TV UI and navigation:** Uses Godot NX, OpenGL Compatibility and a 1280 × 720 TV layout instead of OpenXR, with gamepad navigation, library management, recent songs, online search/download, and settings.
- **Joy-Con motion & Saber Cam:** Reads six-axis Joy-Con samples through `NXMotion` (L/R recenter hands, X recenters player position, Y cycles blade angle modes while paused, + toggles Saber Cam on Songs). Six-axis data does not establish real 3D controller position; see [Motion controls](docs/MOTION-CONTROLS.md) and [Camera tracking](docs/CAMERA-TRACKING.md) for control modes, protocol details, and limits.
- **Format, font & stage support:** Supports complete Noto Sans CJK SC for song titles, V4 metadata and indexed gameplay conversion, selected V3 lighting and stage rotation, synchronized song timing, optional center-wall hiding, and bounded song download/import. See [V4 support](docs/V4-SUPPORT.md) and [technical docs](docs/).
- **Startup & bundled content:** Shows a [resource loading screen](docs/STARTUP.md) after the static boot logo and opens the main menu after render preparation. Three original songs are included; third-party songs are not bundled.

Basic dual-saber response has been checked on Switch. This does not establish sensor angle accuracy, audio latency, GPU completion time, screen scanout or overall device performance. Desktop tests use synthetic input and are not a Switch emulator.

## Repository layout

| Path | Purpose |
| --- | --- |
| `apps/switch/` | Switch app selection, source overlay, assets and NRO/PCK packaging. |
| `apps/ios/SaberCam/` | iPhone point preview and Switch connection. |
| `extensions/` | Shared logic, Joy-Con input, Switch services, gameplay modes and Open Saber integration. |
| `content/` | Original songs, retained assets and applicable notices. |
| `third_party/` | Read-only, pinned Open Saber, Godot NX and Mesa Switch submodules. |
| `tools/`, `tests/` | Composition, builds, dependency gates and reusable tests. |
| `docs/` | Technical documentation and third-party license texts. |
| `native/` | Pinned Godot NX source restoration, overlays and native build tooling. |
| `build/intermediate/current/` | The current generated project, native workspaces, PCK, test logs and temporary files. |
| `build/final/` | The latest NRO only. |

Edit canonical files under `apps/`, `extensions/`, `content/` and `tools/`; never edit `third_party/` submodules or generated projects as a substitute for source changes.

## Prerequisites

- **Git** and **Python 3.10+** (do not run Python with `-O`).
- **Official Godot 4.8-dev7** (`4.8.dev7.official.c971f93e7`) for headless import, PCK export and desktop tests (`GODOT` or `--godot`; on macOS, `source tools/local-env.sh` uses `.local-tools/`).
- **Complete Noto Sans CJK SC Regular OTF** at `apps/switch/assets/fonts/NotoSansCJKsc-Regular.otf` (verified in the exported PCK).
- **Full native rebuilds only:** Apple Container CLI on macOS, host Python 3.12+, and the pinned Godot NX / Mesa / devkitPro dependencies.

For exact commit locks, module baselines, and source composition contracts, see [Build and deployment](docs/BUILD-AND-DEPLOY.md) (in Chinese) and [Build architecture](docs/BUILD-ARCHITECTURE.md).

## Quick start: build and camera helper

Initialize the three upstream submodules as depth-1 shallow checkouts and verify the selected game source:

```sh
git submodule update --init --recursive --depth 1
python3 tools/bootstrap.py
```

### Rebuild game scripts and resources only

When the standalone native program in `build/intermediate/current/native/mesa-return/native-program.nro` remains compatible, reuse it without compiling Mesa or Godot NX:

```sh
source tools/local-env.sh
python3 tools/build_game.py dev --check
python3 tools/build_game.py dev --clean-game
```

### Full rebuild from current sources

On macOS, with Apple Container CLI installed and submodules initialized, run from the repository root:

```sh
source tools/local-env.sh
bash tools/rebuild_switch.sh dev
```

Use `--clean` only when intentionally starting a fresh full rebuild after handling any intermediate files you need to retain. See [Build and deployment](docs/BUILD-AND-DEPLOY.md) (in Chinese) for `--clean-game` / `--clean` scope, compatibility rules, `--release` checks, low-level `tools/build.py` commands, pipeline stages, and Switch FTP deployment verification.

### Camera companion (Saber Cam & macOS)

- **iPhone:** Copy `apps/ios/SaberCam/Config/Local.xcconfig.example` to `Local.xcconfig` (Git-ignored), set `APP_BUNDLE_ID` and `APP_TEAM_ID`, and run via Xcode or `bash tools/build_saber_cam.sh`.
- **macOS:** Run `bash tools/run_camera_macos.sh --refresh` to launch the desktop game with the point-only camera window and local SDL Joy-Con input.

See [Camera tracking](docs/CAMERA-TRACKING.md) (in Chinese) for camera setup, tracking behavior, v4 protocol details, diagnostics, and limits.

## Launching on Switch

Copy `build/final/OpenSaber.nro` to `/switch/OpenSaber/OpenSaber.nro` on your SD card (`sdmc:/switch/OpenSaber/OpenSaber.nro`).

1. On HOME, select an installed game that launches normally.
2. **Hold R while pressing A to launch it**, keeping R held until hbmenu appears.
3. Confirm hbmenu does not show `Applet Mode`, open the OpenSaber directory, and launch OpenSaber.

On Switch, `user://` maps to `sdmc:/OpenSaber/` (with songs in `Songs/` and diagnostics in `Diagnostics/`). See [Switch launch and user data](docs/SWITCH-LAUNCH.md) (in Chinese) for Applet Mode caveats, creating a HOME forwarder shortcut with `nton`, and the full user-data directory layout.

## Data, copyright and notices

Imported songs are stored under `sdmc:/OpenSaber/Songs/`; exit the game before deleting a song directory. User logs, account data, device keys, unknown NSP remnants and unauthorized third-party music must not enter source control or release packages.

Upstream Open Saber is MIT licensed, and OpenSaberPlus is credited for its indexed V4 conversion approach under MIT. Godot, fonts, native libraries and original songs carry their own notices. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the full attribution map, distribution limits, and unresolved provenance; a single repository-wide license for project-owned code has not been selected.
