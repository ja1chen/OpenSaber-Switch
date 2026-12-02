# OpenSaber Motion

[简体中文](README.zh-CN.md) | [Third-party notices / 第三方声明](THIRD_PARTY_NOTICES.md)

OpenSaber Motion is a Nintendo Switch homebrew adaptation of [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber), with Joy-Con motion controls and optional iPhone head and hand tracking through Saber Cam. It builds on the upstream rhythm game, Godot NX and Mesa Switch. This repository maintains the Switch integration, controller and camera input, TV interface, and reproducible build recipes; it does not implement the underlying game engine or graphics driver from scratch.

## Upstream foundations and project contributions

| Foundation | Provided upstream | Maintained in this repository |
| --- | --- | --- |
| [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber) | Game scenes, map loading, core scoring and retained game assets. | Source selection and compatibility patches, Switch UI/navigation, song management and format support, and motion-input integration. |
| [Godot NX](https://github.com/Decryptu/godot), based on [Godot](https://github.com/godotengine/godot) | Engine and Nintendo Switch platform port. | Native overlay, `NXMotion` bridge, required module configuration and build integration. |
| [Mesa Switch](https://github.com/danfromtico/mesa-switch) | Graphics implementation and Switch support. | Pinned Mesa 26 build recipes, declared patches and engine linkage. |
| Apple system frameworks and [SDL](https://github.com/libsdl-org/SDL) | Apple camera/vision/network APIs; SDL controller access for the Mac helper. | Saber Cam, project-owned tracking code, network protocol, sender-side smoothing and distance compensation, and game-coordinate mapping. |
| Fonts and media | Noto and Roboto fonts, plus retained upstream game resources under their applicable terms. | Three original songs and charts; source and license records are maintained separately from code licensing. |

The three `third_party/` submodules are pinned dependencies. Project patches live outside them; generated projects are assembled from selected upstream files and local overlays. OpenSaberPlus is credited for its V4 conversion approach, not used as a runtime dependency. See [build architecture](docs/BUILD-ARCHITECTURE.md) and [third-party notices](THIRD_PARTY_NOTICES.md) for source boundaries and licensing limits. This is an independent homebrew project, not an official Nintendo product or an endorsement by upstream authors.

## Differences from upstream

- Uses Godot NX, OpenGL Compatibility and a 1280 × 720 TV layout instead of the upstream OpenXR interaction path. The menu supports gamepad navigation, library management, recent songs, online search and download, and settings.
- Reads six-axis Joy-Con samples through `NXMotion`. L/R recenter each hand immediately, with Forward as the default blade direction. During play, D-pad up/down moves forward/back; X recenters the player position during play or pause. While paused, Y cycles Forward → Diagonal → Up → Auto tilt → Down and immediately recenters both hands. On Songs, − cycles sorting and + toggles Saber Cam; positions use the camera while connected and automatically return to the Dynamic virtual arm when disconnected. A confirms and B cancels. The pause guide shows L/R and X recentering on the first line, and movement and the selected Y angle mode on the second. Diagonal preserves the saber model's original neutral angle; Auto tilt estimates signed pitch from acceleration. Modes last for the current game process.
- Six-axis data does not establish real 3D controller position or measured arm travel; virtual displacement is not scored as real travel. Auto tilt uses current valid acceleration and can be retried while moving, but motion acceleration can affect its estimate and gravity cannot establish heading.
- Supports complete Noto Sans CJK SC for song titles, V4 metadata and indexed gameplay conversion, selected V3 lighting and stage rotation, synchronized song timing, optional center-wall hiding, and bounded song download/import. See [V4 support](docs/V4-SUPPORT.md) and the other [technical documents](docs/) for supported formats and limits.
- Shows a [resource loading screen](docs/STARTUP.md) after the static boot logo and opens the main menu after render preparation. External song previews use bounded background decoding. Three original songs are included; third-party songs are not bundled.

Basic dual-saber response has been checked on Switch. This does not establish sensor angle accuracy, audio latency, GPU completion time, screen scanout or overall device performance. Desktop tests use synthetic input and are not a Switch emulator.

## Repository layout

| Path | Purpose |
| --- | --- |
| `apps/ios/SaberCam/` | iPhone point preview and Switch connection. |
| `apps/switch/` | Switch app selection, source overlay, assets and NRO/PCK packaging. |
| `extensions/` | Shared logic, Joy-Con input, Switch services, gameplay modes and Open Saber integration. |
| `content/` | Original songs, retained assets and applicable notices. |
| `third_party/` | Read-only, pinned Open Saber, Godot NX and Mesa Switch submodules. |
| `tools/`, `tests/` | Composition, builds, dependency gates and reusable tests. |
| `docs/` | Technical documentation and third-party license texts. |
| `native/` | Pinned Godot NX source restoration, overlays and native build tooling. |
| `build/intermediate/current/` | The current generated project, native workspaces, PCK, test logs and temporary files. |
| `build/final/` | The latest NRO only. |

Edit canonical files under `apps/`, `extensions/`, `content/` and `tools/`; never edit the submodule or a generated project as a substitute for source changes. The source selection and ordered patch contracts live in `extensions/integrations/opensaber/profiles/switch/`. Composition exports selected Git objects, verifies their hashes and the submodule state, then publishes the generated tree only after the checks pass.

## Dependencies

- **Git** and **Python 3.10 or later** for the portable build and dependency checks. Do not run Python with `-O`.
- **Open Saber upstream:** `https://github.com/leandrodreamer/BeepSaber.git`, pinned by the parent repository's submodule gitlink to `64200ad3572b634ae57159e234e87b5e3e5d96eb`. The source-selection manifest permits only reviewed files; the full upstream checkout is not automatically packaged.
- **Official Godot 4.8-dev7** (`4.8.dev7.official.c971f93e7`) for headless import, PCK export and desktop tests. Set `GODOT` or pass `--godot`; on macOS, `source tools/local-env.sh` points to the separate local installation under `.local-tools/`.
- **Complete Noto Sans CJK SC Regular OTF** at `apps/switch/assets/fonts/NotoSansCJKsc-Regular.otf`. Export verifies the raw font in the PCK; editor font availability is not sufficient. The face's provenance and license are in the same directory.
- **Native rebuilds only:** the pinned Godot NX source at `Decryptu/godot` commit `1467fbb330a5085e09f7abdbe308d6dd0e117957`, the verified `native/overlay/`, and the devkitPro toolchain. The submodule gitlink and `native/source-locks/godot-nx.json` lock its source and overlay identity. `native/Dockerfile` pins the `devkitpro/devkita64` image by digest; `native/restore_engine.py` requires Python 3.12 or later. Required modules, including Noise, CSG, FreeType and TextServerAdvanced, are listed in `native/module-baseline.txt`.

## Build and test

The Saber Cam iPhone companion provides an optional local camera connection to Switch. Set `APP_BUNDLE_ID` and `APP_TEAM_ID` in the Git-ignored `apps/ios/SaberCam/Config/Local.xcconfig`; copy `Local.xcconfig.example` from the same directory if needed. Xcode uses those values for local runs; `bash tools/build_saber_cam.sh` also accepts nonempty values from the environment for command-line builds. See [Camera input](docs/CAMERA-TRACKING.md) (Chinese) for setup and limits.

Saber Cam requests 60 FPS from a supported front-camera format, prioritizing formats that reach the output target before choosing the aspect ratio and smallest source format. Output stays within 640 × 480, preserves the source aspect ratio and never upscales a smaller input. Head processing and point preview also have a 60 FPS ceiling; actual capture and inference rates require device measurement. Head position is filtered once on the phone’s background queue. The first sample returns directly; later samples update retained filter state and publish immediately. Head filtering prioritizes viewpoint stability, while hand filtering prioritizes fast motion, without waiting for a frame window or adding another viewpoint-following filter or speed limit. Visual positions do not control blade orientation, and no depth capture is enabled.

The **原始画面** (raw video) and **跟踪点** (tracking points) buttons toggle independently and default to off, retaining the three-point preview. Images stay local and are neither recorded nor transmitted. Body, hand and face observations update independently. An inference error, phone rotation or additional person does not stop sharing. Targets are selected automatically; acquisition, recovery and fast movement do not wait for multi-frame candidate confirmation. Network failures reconnect automatically, and foregrounding resumes sharing if it was active before backgrounding. Automatic association can still select the wrong person during occlusion or crossing. See [Camera input](docs/CAMERA-TRACKING.md#全部条件的处置理由与风险) (Chinese) for every retained or removed condition, its rationale and tradeoffs.

Hand position comes from a line fitted through the four finger-base MCP joints, offset toward the wrist using hand-thickness and handle-radius proportions. It does not use a palm or fingertip centroid. Two reliable MCPs plus a wrist can initialize the estimate; when the fit is unavailable, reliable wrists keep updating with the last learned offset without a half-second cutoff. Head filtering prioritizes stability, allowing more lag than hand tracking. Established hand tracks prioritize knuckle geometry, with continuous label evidence allowing incorrect initial bindings to recover. Body and hand wrist origins are aligned separately to the grip. Reliable hand observations own their positions without body blending. An explicit missing-hand result immediately uses that side’s body wrist; if the wrist is also absent, current shoulder/elbow geometry and the previously observed forearm relationship provide an approximate fallback. Duplicate detections uniquely supported by one complete arm are assigned only to that side; the other side uses its own body estimate. Proximity alone does not disable either hand. If hand inference returns nothing at all, the last hand point retains its original age until the existing lifetime expires. Wrist-side offsets are smoothed independently without delaying hand translation. Until face scale is available, the sender uses the image-coordinate mapping, then automatically enables distance normalization. Position observations share a 350 ms lifetime, independently of six-axis orientation and cut eligibility. The fitted axis is for local preview; visual angle correction and gesture classification are disabled. Old offsets, automatic association and relaxed movement filtering can introduce position errors; recognition quality and latency still require device testing.

Position mode on iPhone and Mac normalizes positions on the sender using stabilized face height to compensate for camera distance. The first qualified head point establishes the position reference, and the default virtual-arm grip spacing provides the mapping baseline; hands can still approach, spread and cross independently. A missing face retains the last scale without blocking IMU control. The v4 protocol sends mirrored, normalized game-plane coordinates with head-point filtering completed. Switch places the received points with its existing X recenter translation and scene bounds; it performs no distance normalization or head smoothing. Both the camera helper and game must support v4. Once they do, changes confined to sender-side filtering with the same protocol require only an updated helper. Older v3 senders retain only basic image mapping with the new game. The sender lowers grip height by 0.185 game units: hands two face heights below the head map to approximately 0.865, matching the default Forward/Dynamic grip, while the viewpoint baseline stays at 1.45. Camera depth z=1 and D-pad forward/back movement remain independent of phone normalization; X recenters the head/hand plane and clears the player’s depth offset. This is not measured depth.

On macOS, `bash tools/run_camera_macos.sh --refresh` launches the desktop game and point-only camera window. By default, 640 × 480 camera tracking supplies grip reference positions and connected Joy-Con six-axis sensors supply blade orientation independently, without visual orientation fusion or a presentation buffer. SDL is built locally into the current intermediate directory and bundled with the helper; no system installation is performed. No `pkg-config` is required. Processing and transport run in the background; absent camera positions retain the last handle position without disabling IMU control. The prior visual direction mode remains opt-in. See [Camera input](docs/CAMERA-TRACKING.md) for dependencies, controls, tests and limitations.

For the relationship between upstream sources, Godot NX, Mesa, the container and build outputs, see [Build architecture and dependencies](docs/BUILD-ARCHITECTURE.md).

Initialize the three upstream submodules as depth-1 shallow checkouts and verify the selected game source. Each fixed gitlink commit must be available from its remote. This command downloads all three source trees:

```sh
git submodule update --init --recursive --depth 1
python3 tools/bootstrap.py
```

### Rebuild only game scripts and resources

When the native program in `build/intermediate/current/native/mesa-return/native-program.nro` is still compatible, reuse it directly without compiling Mesa or Godot NX. Select the pinned Godot editor and check prerequisites first:

```sh
source tools/local-env.sh
python3 tools/build_game.py dev --check
```

This check does not delete files or start a build. To regenerate the game outputs, first handle any old generated game files or test logs you need, then run:

```sh
python3 tools/build_game.py dev --clean-game
```

`--clean-game` removes only the existing generated game project, PCK, candidate NRO and test logs, preserving the native workspace, standalone program and `build/final/`. Omit it if those game outputs do not exist; otherwise the script stops with a prompt. The script checks the standalone program against its native audit hash, overlay, Mesa source and selected recipe files. It then composes current game sources, exports the PCK, runs all host tests and checks their RESULT payloads, and assembles and inspects a new NRO using that program. Only after success does it replace the final file; the previous final NRO remains if the build fails. It does not contact a device, commit Git changes or require a container. `dev` is a display string under 16 UTF-8 bytes, not a declared release version.

If the standalone program or its native audit files have been deleted, this entry point stops and a full rebuild is required; it does not extract the program from the final NRO.

**Compatibility must be checked by the operator:** the program hash identifies the reused program but cannot prove it matches current native sources or supports new resources. Rebuild the native program when Godot NX, Mesa, `native/` overlays or native build options change, or when new resources require a module missing from the existing engine. Also rebuild if compatibility is uncertain; where needed, use `tools/audit_pck_modules.py` with module information matching that engine to check resource dependencies. Host tests do not establish Switch hardware acceptance.

The lower-level `tools/build.py` commands `compose`, `export`, `test`, `assemble` and `inspect`, and `tools/promote_nro.py`, remain available individually. `assemble` requires a standalone program NRO without an ASET trailer. Tests inspect each structured result, check count and failures; logs stay in ignored local storage.

`--release` enables release checks: the parent repository’s committed HEAD must record the upstream submodule commit specified by the source profile, and relevant release inputs must have no uncommitted changes. Without `--release`, uncommitted development inputs are permitted. After verification, `tools/promote_nro.py` moves the current NRO to `build/final/`, retaining only the newest NRO; do not create release ZIPs or `.build.json` files.

For a native rebuild, use `native/restore_engine.py`, `native/build_native.sh` and `native/Dockerfile`; verify the actual resources and module baseline. Before compilation, `native/verify_engine.py` checks the complete pinned upstream source tree and overlay; restore a clean working tree if it contains generated build files. `tools/audit_pck_modules.py` can check PCK resources against native modules, with reports kept in `local/` or the current intermediate directory. Startup diagnostics require a separate candidate; CPU timing does not measure GPU completion, screen scanout or audible output.

### Rebuild everything from current sources

On macOS, use the installed Apple Container CLI, host Python 3.12+, and the pinned Godot editor. Initialize all submodules first. From the repository root:

```sh
source tools/local-env.sh
bash tools/rebuild_switch.sh dev
```

The command above starts a new round only if `build/intermediate/current/` does not exist; otherwise it stops without cleaning. Use `bash tools/rebuild_switch.sh dev --clean` only when deliberately starting a full rebuild and after handling anything you need to retain. After prerequisite checks and before the build starts, it deletes all of `build/intermediate/current/`, including compiled Mesa and engine files, the PCK, logs, and any NRO stored there. It does not delete the container dependency image or files on the Switch. Mesa and the engine are then compiled from source, which can take a long time even with a cached dependency image. For script or resource changes, use the game build flow above after verifying native compatibility; that flow uses `--clean-game` for prior game outputs and preserves the native workspace. This full rebuild does not reuse an old game NRO or a prebuilt native program.

The entry point builds `opensaber-native:current` from `native/mesa26/Containerfile` using the pinned Linux/amd64 devkitPro base. The initial environment build needs network access and installs fixed Python build dependencies inside the Linux image; it does not install macOS software. Cached dependency-image layers can be reused, but Mesa and the engine are compiled from the current source workspaces every new round. If the script starts Apple Container services, it stops them on exit; an already-running service is left running. The dependency image is retained for future builds.

The ordered stages are: verify source selection; prepare the container; export the pinned Godot NX and Mesa submodules; apply the verified overlay and Mesa patch; check the toolchain; compile Mesa; prepare its SDK; compile and audit the engine; compose/export/test the game PCK; assemble and inspect the NRO. Any failed stage stops the pipeline. Native source and intermediate files stay under `build/intermediate/current/native/`, and stage logs are under `build/intermediate/current/logs/`.

After inspection, the result is promoted to `build/final/OpenSaber.nro`. Native audit results are in `native/mesa-return/NATIVE-CHECK.json` beneath that same current directory. The pipeline checks ELF/NRO identity, linked libraries, native modules, font inclusion and structured host-test results. It does not claim Switch boot or gameplay acceptance. Deployment is a separate, explicitly requested step after these checks; no device is contacted by the rebuild script, and no Git commit is created.

The individual entry points remain available for diagnosis: `native/restore_engine.py`, `native/mesa26/prepare_source.py`, `build_mesa.sh`, `prepare_sdk.py` and `build_engine.sh`. These are stages of the pipeline, not a substitute for preparing its container environment. Re-running a native build on a workspace containing generated files requires a fresh round.

After an explicitly requested Switch deployment, close the game and enable the device’s FTP file service. Upload the verified NRO under a temporary filename, read it back and compare both its size and SHA-256, then replace the configured application NRO and verify that final path again. Preserve the previous file until final verification succeeds. Launch and gameplay checks on the Switch are still required; FTP readback proves file delivery only. Keep device addresses and transfer logs in ignored local storage.

Godot NX is an engine branch based on the pinned Godot commit with Switch platform support. Mesa is a separate implementation of graphics APIs and drivers such as OpenGL ES and EGL, which Godot NX uses to access Switch graphics hardware. `native/mesa26/` contains the project's Mesa 26 build recipe and patch; its external source is pinned in `native/source-locks/mesa-switch.json`. Those sources and tools are needed only to rebuild that variant. The ordinary devkitPro native build does not require a Mesa 26 prefix. An existing NRO contains its native program and does not need these local source directories to run.

## Launching on Switch

Copy `build/final/OpenSaber.nro` to `/switch/OpenSaber/OpenSaber.nro` on the SD card (`sdmc:/switch/OpenSaber/OpenSaber.nro` on Switch). These instructions assume an existing working Atmosphère/hbmenu setup and the required launch environment. The project builds an NRO; it does not create a HOME icon.

### Full application mode (game mode)

1. On HOME, select an installed game that launches normally.
2. **Hold R while pressing A to launch it.** Keep R held through any user-selection screen until hbmenu appears.
3. Check that hbmenu does not show `Applet Mode`, open the OpenSaber directory and launch OpenSaber.

This is title takeover: using an installed game to launch hbmenu. It is not R + Album. Custom bindings in `atmosphere/config/override_config.ini` take precedence; see the [Atmosphère configuration template](https://github.com/Atmosphere-NX/Atmosphere/blob/master/config_templates/override_config.ini).

### Album entry

With the default Atmosphère configuration, opening Album from HOME enters hbmenu, where you can select OpenSaber. This runs in **Applet Mode**, with different resource limits from full application mode. Album mode is not the project's validation baseline for the complete game; use full application mode or a verified HOME forwarder for play. If Album opens photos instead, check the device's existing override configuration rather than assuming a universal button binding.

### Creating a HOME shortcut

A shortcut is a **forwarder** pointing to the SD-card NRO, not the complete game embedded in an icon. Use an external forwarder tool. For example, after independently preparing the [NTON prerequisites](https://github.com/rlaphoenix/nton#readme), run from the repository root:

```sh
nton build build/final/OpenSaber.nro --sdmc "/switch/OpenSaber/OpenSaber.nro"
```

Follow the tool's instructions to install the generated forwarder NSP in a compatible device environment, then launch its OpenSaber icon from HOME. This is separate from project builds and FTP transfer: copying an NRO does not create an icon. This repository provides no forwarder installer and does not automatically prepare its dependencies or change device configuration.

Keep the NRO at the configured path. Future game updates only require closing the game and replacing that NRO; a changed path requires a new shortcut. Check system-version compatibility with the chosen tool. If the shortcut fails, first test the NRO through full application mode.

### User data

On Switch, `user://` maps to `sdmc:/OpenSaber/` at the SD-card root. Settings, scores, play history and controller profiles live directly there; songs use `Songs/`, diagnostics use `Diagnostics/` (with early native startup output in `launch.log`), and caches use `cache/` or the engine's own cache subdirectories. Download staging uses `temp/` and LAN imports use `LanImport/`. Desktop builds use `OpenSaber` under the system user-data location, not an SD-card path.

## Data, copyright and notices

Imported songs are stored on the Switch under `sdmc:/OpenSaber/Songs/`. Exit the game before deleting a song directory. User logs, account data, device keys, unknown NSP remnants and unauthorized third-party music must not enter source control or release packages. The project does not automatically change device security settings, obtain keys or install software; a working device-side forwarder does not establish that a full NSP has platform certification.

Upstream Open Saber is MIT licensed. OpenSaberPlus is cited for an indexed V4 conversion approach and its MIT notice is retained; it is not the pinned game upstream or a runtime dependency. Godot, fonts, native libraries and original songs have their own notices. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the attribution map and unresolved provenance. A single repository-wide license for project-owned code has not been selected; do not infer one from a third-party license.

Portable PCK export embeds the retained copyright and license texts under `licenses/`, alongside the game resources. This does not certify unresolved asset permissions or complete Mesa 26 copyright coverage; see the distribution limits in the third-party notices. Existing NRO files are unchanged until rebuilt.
