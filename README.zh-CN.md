# OpenSaber Switch

[English](README.md) | [第三方声明](THIRD_PARTY_NOTICES.md)

OpenSaber Switch 是基于 [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber) 的 Nintendo Switch 自制游戏适配项目，提供 Joy-Con 体感控制，并可通过 iPhone 辅助应用 Saber Cam 跟踪头部和双手。项目建立在上游节奏游戏、Godot NX 和 Mesa Switch 之上；本仓库维护 Switch 集成、手柄与摄像头输入、电视界面和可复现构建配方，不将底层游戏引擎或图形驱动作为本项目原创。

## 上游基础与本项目贡献

| 基础组件 | 上游提供 | 本仓库维护 |
| --- | --- | --- |
| [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber) | 游戏场景、谱面读取、基础评分和保留的游戏资源。 | 源码筛选及兼容补丁、Switch 界面与导航、曲库和谱面格式支持、体感输入集成。 |
| [Godot NX](https://github.com/Decryptu/godot)，基于 [Godot](https://github.com/godotengine/godot) | 引擎及 Nintendo Switch 平台移植。 | 原生 overlay、`NXMotion` 桥接、必需模块配置及构建集成。 |
| [Mesa Switch](https://github.com/danfromtico/mesa-switch) | 图形实现及 Switch 支持。 | 固定 Mesa 26 的构建配方、声明的项目补丁和引擎链接集成。 |
| Apple 系统框架和 [SDL](https://github.com/libsdl-org/SDL) | Apple 相机、视觉识别和网络 API；Mac 辅助程序使用的 SDL 手柄接口。 | Saber Cam、自有跟踪代码、网络协议、发送端平滑与远近补偿、游戏坐标映射。 |
| 字体与媒体 | Noto、Roboto 字体及保留的上游游戏资源，各自遵循适用条款。 | 三首原创歌曲与谱面；资源来源与许可单独记录，不从代码许可推定。 |

`third_party/` 的三个子模块均固定提交；项目补丁保存在子模块之外，生成工程由筛选后的上游文件和本地覆盖层装配而成。OpenSaberPlus 是 V4 转换思路的参考，不是运行时依赖。来源边界和许可限制见[构建架构](docs/BUILD-ARCHITECTURE.md)与[第三方声明](THIRD_PARTY_NOTICES.md)。本项目是独立自制软件，不是 Nintendo 官方产品，也不代表上游作者背书。

## 与原版的主要差异

- **Switch 电视界面与导航**：使用 Godot NX、OpenGL Compatibility 和 1280 × 720 电视布局替代原版 OpenXR 交互路径；菜单支持手柄导航、曲库管理、最近游玩、在线搜索下载和设置。
- **Joy-Con 体感与 Saber Cam**：通过 `NXMotion` 读取 Joy-Con 六轴样本（L/R 归位手柄角度，X 回中位置，暂停时 Y 切换角度归位模式，歌曲页 + 开关 Saber Cam）。六轴数据不能证明真实三维手柄位置；具体控制模式、协议与限制见[体感归位](docs/MOTION-CONTROLS.md)和[摄像头输入](docs/CAMERA-TRACKING.md)。
- **谱面格式、字体与舞台**：支持完整 Noto Sans CJK SC 歌名、V4 元数据和索引谱面转换、部分 V3 灯光和舞台旋转、歌曲时序同步、中央墙隐藏及有边界的歌曲下载导入。具体格式与限制见 [V4 支持](docs/V4-SUPPORT.md)及其他[技术文档](docs/)。
- **启动与内置曲目**：静态启动 Logo 后进入[资源加载页](docs/STARTUP.md)，完成渲染资源预热后显示主菜单。内置三首原创歌曲，不随包分发第三方歌曲。

双剑基本响应已在 Switch 上检查；这不证明传感器角度精度、音频延迟、GPU 完成时间、屏幕扫描或整体性能。桌面测试使用合成输入，不是 Switch 模拟器。

## 目录

| 路径 | 用途 |
| --- | --- |
| `apps/switch/` | Switch 产品选择、源码映射、资源和 NRO/PCK 打包。 |
| `apps/ios/SaberCam/` | iPhone 位置预览与 Switch 连接。 |
| `extensions/` | 共享逻辑、Joy-Con 输入、Switch 服务、游戏模式和 Open Saber 集成。 |
| `content/` | 原创歌曲、保留资源及适用声明。 |
| `third_party/` | 固定提交的只读 Open Saber、Godot NX 和 Mesa Switch 子模块。 |
| `tools/`、`tests/` | 装配、构建、依赖门禁和可复用测试。 |
| `docs/` | 技术说明和第三方许可证。 |
| `native/` | 固定 Godot NX 源码恢复、overlay 和原生构建工具。 |
| `build/intermediate/current/` | 当前一轮的生成工程、原生工作区、PCK、测试日志和临时文件。 |
| `build/final/` | 仅保留最新版 NRO。 |

只修改 `apps/`、`extensions/`、`content/` 和 `tools/` 中的权威源码；不要把子模块或生成工程的修改当成源码修改。

## 依赖

- **Git 与 Python 3.10+**：用于独立构建和依赖检查；不要使用 Python `-O`。
- **官方 Godot 4.8-dev7**（`4.8.dev7.official.c971f93e7`）：用于无界面导入、PCK 导出和桌面测试（通过 `GODOT` 或 `--godot` 指定；macOS 可执行 `source tools/local-env.sh` 使用 `.local-tools/` 下的安装）。
- **完整 Noto Sans CJK SC Regular OTF**：`apps/switch/assets/fonts/NotoSansCJKsc-Regular.otf`（导出时会验证 PCK 中的原始字体）。
- **仅完整原生重建需要**：macOS 上的 Apple Container CLI、主机 Python 3.12+，以及固定的 Godot NX、Mesa 与 devkitPro 工具链。

精确的提交锁定、模块基线与源码装配契约见[构建、校验与部署说明](docs/BUILD-AND-DEPLOY.md)及[构建架构与依赖](docs/BUILD-ARCHITECTURE.md)。

## 快速开始：构建与摄像头辅助

以深度 1 的浅克隆初始化三个上游子模块并检查选定的游戏来源：

```sh
git submodule update --init --recursive --depth 1
python3 tools/bootstrap.py
```

### 仅重建游戏脚本和资源

当 `build/intermediate/current/native/mesa-return/native-program.nro` 中的原生程序仍兼容时，可以直接复用它，无需编译 Mesa 或 Godot NX：

```sh
source tools/local-env.sh
python3 tools/build_game.py dev --check
python3 tools/build_game.py dev --clean-game
```

### 从当前源码完整重建

macOS 需已安装 Apple Container CLI 并初始化全部子模块，从仓库根目录执行：

```sh
source tools/local-env.sh
bash tools/rebuild_switch.sh dev
```

仅在确定要开始全新一轮完整重建、并已处理需要保留的中间文件时，才添加 `--clean`。有关 `--clean-game` / `--clean` 清理范围、兼容性判断、`--release` 发布检查、`tools/build.py` 低层命令、容器流水线阶段以及 Switch FTP 部署校验，见[构建、校验与部署说明](docs/BUILD-AND-DEPLOY.md)。

### 摄像头辅助程序（Saber Cam 与 macOS）

- **iPhone**：将 `apps/ios/SaberCam/Config/Local.xcconfig.example` 复制为 `Local.xcconfig`（Git 已忽略），填写 `APP_BUNDLE_ID` 和 `APP_TEAM_ID` 后通过 Xcode 或 `bash tools/build_saber_cam.sh` 构建。
- **macOS**：执行 `bash tools/run_camera_macos.sh --refresh` 启动桌面游戏、纯点位窗口与本地 SDL 手柄输入。

摄像头设置、跟踪行为、v4 协议、诊断与限制见[摄像头输入](docs/CAMERA-TRACKING.md)。

## 在 Switch 上启动游戏

将 `build/final/OpenSaber.nro` 放到 SD 卡的 `/switch/OpenSaber/OpenSaber.nro`（Switch 路径为 `sdmc:/switch/OpenSaber/OpenSaber.nro`）。

1. 回到 HOME，选中一个已安装、可以正常启动的游戏。
2. **按住 R，再按 A 启动游戏**，保持按住 R 直到进入 hbmenu。
3. 确认 hbmenu 没有显示 `Applet Mode`，进入 OpenSaber 目录并启动 OpenSaber。

Switch 的 `user://` 固定映射到 `sdmc:/OpenSaber/`（歌曲位于 `Songs/`，诊断位于 `Diagnostics/`）。相册入口（Applet Mode）限制、使用 `nton` 创建 HOME 桌面转发器快捷方式以及完整数据目录说明见[Switch 启动方式与数据目录](docs/SWITCH-LAUNCH.md)。

## 数据、版权与声明

导入的歌曲位于 `sdmc:/OpenSaber/Songs/`，删除歌曲目录前请先退出游戏。用户日志、账号资料、设备密钥、未知 NSP 残留和未授权第三方音乐不得进入源码或发布包。

Open Saber 上游采用 MIT 许可，项目参考了 OpenSaberPlus 的 V4 索引转换思路并保留其 MIT 许可。Godot、字体、原生库和原创歌曲各有相应声明，完整归属、分发限制与待核实事项见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)；项目自有代码尚未选定统一的仓库级许可证。
