# Third-party notices / 第三方声明

[English](#english) | [简体中文](#简体中文)

## English

These references identify the licenses and provenance retained with the project. They do not change the terms of any component. A repository-wide license for project-owned code has not been selected.

| Component | Attribution and license location |
| --- | --- |
| Open Saber upstream | MIT; copyright Holger Dammertz. The fixed upstream submodule retains its own history and [LICENSE](third_party/opensaber/LICENSE). |
| OpenSaberPlus | MIT; copyright Holger Dammertz and Alexander Pruss. Its indexed V4 conversion approach is referenced by this project's implementation. See [the complete notice](content/licenses/OpenSaberPlus-MIT.txt) and [V4 support](docs/V4-SUPPORT.md). It is not the pinned upstream or a runtime dependency. |
| Godot and Godot NX | The fixed external source is recorded in [godot-nx.json](native/source-locks/godot-nx.json). See the [Godot MIT notice](docs/licenses/Godot-MIT.txt), [third-party notices](docs/licenses/Godot-third-party.txt) and [native license collection](docs/licenses/native/). The native collection covers the engine, Switch libraries, compiler runtime, graphics stack and bundled dependencies. |
| Mesa for Switch | The external Mesa 26 source and project patch identities are recorded in [mesa-switch.json](native/source-locks/mesa-switch.json); build integration is in `native/mesa26/`. Consult the licenses in the selected Mesa source; the existing [native license collection](docs/licenses/native/mesa/) describes its documented native baseline and does not replace a license review for another Mesa version. |
| Noto Sans CJK SC | See the [OFL license](apps/switch/assets/fonts/OFL.txt) and [font provenance](apps/switch/assets/fonts/FONT-PROVENANCE.json). The retained legacy UI font's copyright information is in [FONT-COPYRIGHT](content/legacy-assets/FONT-COPYRIGHT). |
| SDL for the macOS camera helper | SDL 3.4.18, zlib license; source and checksum pinned by [the local build recipe](tools/prepare_camera_sdl.sh). See [retained license](docs/licenses/SDL-zlib.txt) and [upstream](https://github.com/libsdl-org/SDL/tree/release-3.4.18). |
| Camera tracking reference | Adapted source from the user-provided `camera-saber-demo`, including its synthetic tests; see [scope and modifications](docs/CAMERA-TRACKING.md). The supplied checkout has no separate license declaration. This attribution does not assign it an MIT license. |
| Motion foundation | The retained Joy-Con motion foundation carries the [original diagnostic MIT license](extensions/inputs/joycon/vendor/probe-v040/LICENSE). |
| Original songs and charts | First Light, Ember Drift and Neon Tide have their own origin and MIT notices under [content/legacy-assets](content/legacy-assets/); see also the [original music notice](docs/licenses/Original-music-MIT.txt). Third-party songs are not bundled. |

## 简体中文

以下列出项目保留的许可证和来源，不改变任何组件的许可条款。项目自有代码尚未选定统一的仓库级许可证。

| 组件 | 归属与许可位置 |
| --- | --- |
| Open Saber 上游 | MIT 许可；版权归 Holger Dammertz。固定上游子模块保留其独立历史和 [LICENSE](third_party/opensaber/LICENSE)。 |
| OpenSaberPlus | MIT 许可；版权归 Holger Dammertz 和 Alexander Pruss。本项目的 V4 实现参考了其索引转换思路，见[完整许可](content/licenses/OpenSaberPlus-MIT.txt)和 [V4 支持](docs/V4-SUPPORT.md)。它不是固定游戏上游，也不是运行时依赖。 |
| Godot 与 Godot NX | 固定的外部来源记录在 [godot-nx.json](native/source-locks/godot-nx.json)。见 [Godot MIT 许可](docs/licenses/Godot-MIT.txt)、[第三方声明](docs/licenses/Godot-third-party.txt)和[原生许可证集合](docs/licenses/native/)。原生集合包含引擎、Switch 库、编译器运行库、图形栈及内置依赖。 |
| Mesa for Switch | Mesa 26 外部源码与项目补丁身份记录在 [mesa-switch.json](native/source-locks/mesa-switch.json)，构建集成位于 `native/mesa26/`。许可应核对所选 Mesa 源码；现有[原生许可集合](docs/licenses/native/mesa/)对应其记录的原生基线，不能代替对其他 Mesa 版本的许可核查。 |
| Noto Sans CJK SC | 见 [OFL 许可](apps/switch/assets/fonts/OFL.txt)和[字体来源](apps/switch/assets/fonts/FONT-PROVENANCE.json)。保留的旧界面字体版权说明见 [FONT-COPYRIGHT](content/legacy-assets/FONT-COPYRIGHT)。 |
| macOS 摄像头程序的 SDL | SDL 3.4.18，zlib 许可；[本地构建配方](tools/prepare_camera_sdl.sh)固定来源和散列。见[保留的许可](docs/licenses/SDL-zlib.txt)及[上游源码](https://github.com/libsdl-org/SDL/tree/release-3.4.18)。 |
| 摄像头追踪参考 | 从用户提供的 `camera-saber-demo` 纳入追踪源码和合成测试，范围及适配见[摄像头输入](docs/CAMERA-TRACKING.md)。所提供工程没有独立许可声明，本归属说明不将其指定为 MIT 许可。 |
| 运动基础代码 | 保留的 Joy-Con 运动基础代码采用[原始诊断项目 MIT 许可](extensions/inputs/joycon/vendor/probe-v040/LICENSE)。 |
| 原创歌曲与谱面 | First Light、Ember Drift、Neon Tide 的来源与 MIT 许可随各自目录保存在 [content/legacy-assets](content/legacy-assets/)；另见[原创音乐声明](docs/licenses/Original-music-MIT.txt)。不随包分发第三方歌曲。 |
