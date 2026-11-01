# Third-party notices / 第三方声明

[English](#english) | [简体中文](#简体中文)

## English

These references identify the licenses and provenance retained with the project. They do not change the terms of any component. A repository-wide license for project-owned code has not been selected.

| Component | Attribution and license location |
| --- | --- |
| Open Saber upstream | Source code: MIT; copyright Holger Dammertz. The fixed upstream submodule retains its own history and [LICENSE](third_party/opensaber/LICENSE). |
| OpenSaberPlus | MIT; copyright Holger Dammertz and Alexander Pruss. Its indexed V4 conversion approach is referenced by this project's implementation. See [the complete notice](content/licenses/OpenSaberPlus-MIT.txt) and [V4 support](docs/V4-SUPPORT.md). It is not the pinned upstream or a runtime dependency. |
| Godot and Godot NX | The fixed external source is recorded in [godot-nx.json](native/source-locks/godot-nx.json). See the [Godot MIT notice](docs/licenses/Godot-MIT.txt), [third-party notices](docs/licenses/Godot-third-party.txt) and [native license collection](docs/licenses/native/). The native collection covers the engine, Switch libraries, compiler runtime, graphics stack and bundled dependencies. |
| Mesa for Switch | The external Mesa 26 source and project patch identities are recorded in [mesa-switch.json](native/source-locks/mesa-switch.json); build integration is in `native/mesa26/`. Consult the licenses in the selected Mesa source; the existing [native license collection](docs/licenses/native/mesa/) describes its documented native baseline and does not replace a license review for another Mesa version. |
| Noto Sans CJK SC | See the [OFL license](apps/switch/assets/fonts/OFL.txt) and [font provenance](apps/switch/assets/fonts/FONT-PROVENANCE.json). The retained legacy UI font's copyright information is in [FONT-COPYRIGHT](content/legacy-assets/FONT-COPYRIGHT). |
| SDL for the macOS camera helper | SDL 3.4.18, zlib license; source and checksum pinned by [the local build recipe](tools/prepare_camera_sdl.sh). See [retained license](docs/licenses/SDL-zlib.txt) and [upstream](https://github.com/libsdl-org/SDL/tree/release-3.4.18). |
| Camera tracking reference | Adapted source from the user-provided `camera-saber-demo`, including its synthetic tests; see [scope and modifications](docs/CAMERA-TRACKING.md). The reference project is the maintainer's own test code; the incorporated code falls within the project-owned licensing scope. Its dependencies retain their own licenses. |
| Motion foundation | The retained Joy-Con motion foundation carries the [original diagnostic MIT license](extensions/inputs/joycon/vendor/probe-v040/LICENSE). |
| Original songs and charts | First Light, Ember Drift and Neon Tide have their own origin and MIT notices under [content/legacy-assets](content/legacy-assets/); see also the [original music notice](docs/licenses/Original-music-MIT.txt). Third-party songs are not bundled. |

### Distribution scope and unresolved provenance

- Third-party licenses remain applicable to their components, including modified copies. A project license does not replace these terms or grant rights to unrelated music, images, trademarks or platform software.
- Roboto and Roboto Mono use Apache-2.0: see [font notices](docs/licenses/Font-notices.txt) and [license](docs/licenses/Roboto-Apache-2.0.txt). Noto fonts remain under OFL, including the retained renamed UI derivative.
- The startup clip's [source record](apps/switch/assets/intro/SOURCE.json) identifies user-supplied AI-generated visuals and audio. The generation service and applicable redistribution terms have not been documented. Retained upstream images and sound effects also need asset-specific provenance; the upstream README describes its MIT grant as covering source code. These assets must not be described as project-owned MIT media without supporting permission.
- The [native collection](docs/licenses/native/README.md) distinguishes current dependencies from retained notices for older builds. Mesa 20 notices alone do not establish coverage of Mesa 26.2.4. Preserve current component copyrights and applicable license texts when distributing the NRO.
- Historical `nsp-builder4` code is not a current dependency. Publishing full Git history still publishes its GPL-licensed hacBrewPack and Apache-licensed mbedTLS sources. Their original terms remain in force; compatibility of that historical combination has not been established by this project's license. Removing the current directory does not remove it from history.
- Downloading a song does not grant redistribution rights. The included original songs do not license external songs or the startup audio.

## 简体中文

以下列出项目保留的许可证和来源，不改变任何组件的许可条款。项目自有代码尚未选定统一的仓库级许可证。

| 组件 | 归属与许可位置 |
| --- | --- |
| Open Saber 上游 | 源码采用 MIT 许可；版权归 Holger Dammertz。固定上游子模块保留其独立历史和 [LICENSE](third_party/opensaber/LICENSE)。 |
| OpenSaberPlus | MIT 许可；版权归 Holger Dammertz 和 Alexander Pruss。本项目的 V4 实现参考了其索引转换思路，见[完整许可](content/licenses/OpenSaberPlus-MIT.txt)和 [V4 支持](docs/V4-SUPPORT.md)。它不是固定游戏上游，也不是运行时依赖。 |
| Godot 与 Godot NX | 固定的外部来源记录在 [godot-nx.json](native/source-locks/godot-nx.json)。见 [Godot MIT 许可](docs/licenses/Godot-MIT.txt)、[第三方声明](docs/licenses/Godot-third-party.txt)和[原生许可证集合](docs/licenses/native/)。原生集合包含引擎、Switch 库、编译器运行库、图形栈及内置依赖。 |
| Mesa for Switch | Mesa 26 外部源码与项目补丁身份记录在 [mesa-switch.json](native/source-locks/mesa-switch.json)，构建集成位于 `native/mesa26/`。许可应核对所选 Mesa 源码；现有[原生许可集合](docs/licenses/native/mesa/)对应其记录的原生基线，不能代替对其他 Mesa 版本的许可核查。 |
| Noto Sans CJK SC | 见 [OFL 许可](apps/switch/assets/fonts/OFL.txt)和[字体来源](apps/switch/assets/fonts/FONT-PROVENANCE.json)。保留的旧界面字体版权说明见 [FONT-COPYRIGHT](content/legacy-assets/FONT-COPYRIGHT)。 |
| macOS 摄像头程序的 SDL | SDL 3.4.18，zlib 许可；[本地构建配方](tools/prepare_camera_sdl.sh)固定来源和散列。见[保留的许可](docs/licenses/SDL-zlib.txt)及[上游源码](https://github.com/libsdl-org/SDL/tree/release-3.4.18)。 |
| 摄像头追踪参考 | 从用户提供的 `camera-saber-demo` 纳入追踪源码和合成测试，范围及适配见[摄像头输入](docs/CAMERA-TRACKING.md)。参考工程为维护者自有测试代码，纳入部分属于项目自有代码的授权范围；其依赖仍保留各自许可。 |
| 运动基础代码 | 保留的 Joy-Con 运动基础代码采用[原始诊断项目 MIT 许可](extensions/inputs/joycon/vendor/probe-v040/LICENSE)。 |
| 原创歌曲与谱面 | First Light、Ember Drift、Neon Tide 的来源与 MIT 许可随各自目录保存在 [content/legacy-assets](content/legacy-assets/)；另见[原创音乐声明](docs/licenses/Original-music-MIT.txt)。不随包分发第三方歌曲。 |

### 分发范围与待核实来源

- 第三方组件及其修改副本继续遵循自身条款。项目许可证不替代这些条款，也不授予无关音乐、图片、商标或平台软件的权利。
- Roboto 和 Roboto Mono 采用 Apache-2.0，见[字体声明](docs/licenses/Font-notices.txt)及[许可](docs/licenses/Roboto-Apache-2.0.txt)。Noto 字体及保留的改名 UI 衍生字体仍采用 OFL。
- 启动片段的[来源记录](apps/switch/assets/intro/SOURCE.json)记录画面和音频为用户提供的 AI 生成素材，尚未记录生成服务及适用的再分发条款。保留的上游图片、音效也需要资源层面的来源依据；上游 README 将 MIT 授权描述为覆盖源码。在取得依据前，不将这些资源声明为项目自有 MIT 媒体。
- [原生声明集合](docs/licenses/native/README.md)区分当前依赖与保留的旧构建声明。Mesa 20 声明不能单独证明覆盖 Mesa 26.2.4。分发 NRO 时需保留当前组件的版权及适用许可文本。
- 历史 `nsp-builder4` 不是当前依赖，但公开完整 Git 历史仍会公开其中 GPL 授权的 hacBrewPack 和 Apache 授权的 mbedTLS 源码。原有条款继续适用；项目许可证不证明该历史组合兼容。删除当前目录不等于移除历史。
- 歌曲下载不产生再分发授权。内置原创歌曲的许可不覆盖外部歌曲或启动音频。
