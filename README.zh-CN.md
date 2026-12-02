# OpenSaber Motion

[English](README.md) | [第三方声明 / Third-party notices](THIRD_PARTY_NOTICES.md)

OpenSaber Motion 是基于 [Open Saber / BeepSaber](https://github.com/leandrodreamer/BeepSaber) 的 Nintendo Switch 自制游戏适配项目，提供 Joy-Con 体感控制，并可通过 iPhone 辅助应用 Saber Cam 跟踪头部和双手。项目建立在上游节奏游戏、Godot NX 和 Mesa Switch 之上；本仓库维护 Switch 集成、手柄与摄像头输入、电视界面和可复现构建配方，不将底层游戏引擎或图形驱动作为本项目原创。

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

- 使用 Godot NX、OpenGL Compatibility 和 1280 × 720 电视布局，替代原版 OpenXR 交互路径。菜单支持手柄导航、曲库管理、最近游玩、在线搜索下载和设置。
- 通过 `NXMotion` 读取 Joy-Con 六轴样本。L/R 分别立即归位手柄角度，默认 Forward（前方）；暂停时 Y 循环切换角度归位模式并立即归位双手，游戏中左侧方向键上下控制前后移动，X 回中位置。歌曲页通过 − 切换排序、右上角 + 开关 Saber Cam；连接后位置由摄像头控制，未连接时自动使用 Dynamic 虚拟手臂。A 确认、B 取消；暂停底部第一行显示 L/R 和 X 回中，第二行显示前后移动和 Y 当前角度模式。模式含义见[体感归位](docs/MOTION-CONTROLS.md)。
- 六轴数据不能证明真实三维手柄位置或挥臂距离，虚拟位移不作为真实挥臂距离计分。Auto 倾角使用当前有效加速度，允许运动中重复归位；运动加速度可能影响估计，重力不能确定水平航向。
- 支持完整 Noto Sans CJK SC 歌名、V4 元数据和索引谱面转换、部分 V3 灯光和舞台旋转、歌曲时序同步、中央墙隐藏及有边界的歌曲下载导入。具体格式与限制见 [V4 支持](docs/V4-SUPPORT.md)及其他[技术文档](docs/)。
- 静态启动 Logo 后进入[资源加载页](docs/STARTUP.md)，完成渲染资源预热后显示主菜单。外部歌曲预览使用有界后台解码。内置三首原创歌曲，不随包分发第三方歌曲。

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

只修改 `apps/`、`extensions/`、`content/` 和 `tools/` 中的 canonical 源码；不要把子模块或生成工程的修改当成源码修改。来源筛选和有序补丁契约位于 `extensions/integrations/opensaber/profiles/switch/`。装配从固定 Git 对象导出选定文件，检查散列及子模块状态，全部通过后才发布生成树。

## 依赖

- **Git** 和 **Python 3.10 或更高版本**用于 portable 构建和依赖检查；不要使用 Python `-O`。
- **Open Saber 上游：**`https://github.com/leandrodreamer/BeepSaber.git`，由父仓库子模块 gitlink 固定到 `64200ad3572b634ae57159e234e87b5e3e5d96eb`。来源清单只允许已审查的文件进入生成工程，不会自动打包完整上游。
- **官方 Godot 4.8-dev7**（`4.8.dev7.official.c971f93e7`）用于无界面导入、PCK 导出和桌面测试。设置 `GODOT` 或传入 `--godot`；macOS 可执行 `source tools/local-env.sh`，使用 `.local-tools/` 下的独立安装。
- **完整 Noto Sans CJK SC Regular OTF**：`apps/switch/assets/fonts/NotoSansCJKsc-Regular.otf`。导出会验证 PCK 中的原始字体，编辑器能显示字体不等于最终 PCK 已包含它。来源和许可位于同目录。
- **仅原生重建需要：**固定的 `Decryptu/godot` 源码提交 `1467fbb330a5085e09f7abdbe308d6dd0e117957`、经过校验的 `native/overlay/` 和 devkitPro 工具链。子模块 gitlink 和 `native/source-locks/godot-nx.json` 共同锁定源码及 overlay 身份。`native/Dockerfile` 通过 digest 固定 `devkitpro/devkita64` 镜像；`native/restore_engine.py` 需要 Python 3.12 或更高版本。Noise、CSG、FreeType、TextServerAdvanced 等所需模块见 `native/module-baseline.txt`。

## 构建与测试

iPhone 辅助应用 Saber Cam 的签名信息放在 Git 忽略的 `apps/ios/SaberCam/Config/Local.xcconfig` 中；没有该文件时复制同目录的 `Local.xcconfig.example`。填写 `APP_BUNDLE_ID` 和 `APP_TEAM_ID` 后即可在 Xcode 中使用，命令行构建和连接说明见[摄像头输入](docs/CAMERA-TRACKING.md)。

Saber Cam 从前置摄像头支持的格式中请求 60 FPS，优先使用能达到目标输出尺寸的格式；输出不超过 640 × 480，保持原始宽高比且不放大低清图像。头部识别和点位预览上限同为 60 FPS，实际采集和识别帧率须在真机测量。头部在手机后台只做一次自适应滤波，首点直接输出，之后保留历史状态逐点计算并立即发布；优先稳定视角，手部另用快速响应参数；不等待多帧凑齐，也不叠加视点追赶或限速。视觉位置不控制剑朝向，未启用深度采集。

共享按钮下方的 **原始画面** 与 **跟踪点** 可独立开关，默认关闭，保留头、手三点预览；图像仅本地显示，不录制或传输。身体、手、脸独立更新，单次识别错误、转动手机或多人入镜不停止共享。目标自动选取，不需人点选；首次、重获、快速移动均不等待多帧候选确认。网络异常自动重连，后台暂停后返回前台自动恢复之前开启的共享。自动选取在遮挡和交叉时仍可能跟错人。全部保留/移除条件、理由与风险见[摄像头输入](docs/CAMERA-TRACKING.md#全部条件的处置理由与风险)。

手部以食指至小指的 MCP 指根拟合线段，按手部厚度和握柄半径比例向腕侧偏移，得到握柄参考位置，不以掌心或指尖平均值定位。至少两个可靠指根加腕点即可初始化；几何不足时，可靠腕点携带最近学习的偏移继续定位，不因偏移超过半秒就停止。头部以视角稳定为第一优先级，接受比手部更慢的跟随；手部继续优先快速响应。已有手部轨迹优先依据指根，左右标签以连续权重纠正初次反绑。身体和手模型的腕点分别对齐到握柄坐标；可靠手部独占位置输出，身体不再混入；明确缺手时立即由自己的身体腕点补位，腕点也缺失时可根据肩肘和此前学到的前臂关系近似估算。完整手臂唯一支持一侧时，重复识别到的同一只手只归属该侧，另一侧使用自己的身体估计；不会仅因两手靠近停用它们。完全无手部回调时，旧手点保留至现有可用期结束。腕侧偏移独立平滑，不增加手部平移等待。缺少初始脸尺度时发送端先用图像映射，尺度可用后自动做远近补偿；位置可用期统一为 350 ms，独立于六轴角度和切击资格。拟合轴只作本地预览，未启用视觉角度纠偏或手势分类。旧偏移、自动关联和放开的移动筛选都可能带来定位误差，实际识别率与延迟须在真机验证。

iPhone 与 Mac 的位置模式在发送端使用稳定脸框高度补偿摄像头远近，首次合格头点自动建立位置参考，以默认虚拟手臂的持剑间距作为映射基准；双手仍可独立靠拢、展开和交叉。脸部暂缺时保持最近尺度，不阻塞六轴控制。v4 协议只发送已完成镜像、远近补偿和头部平滑的游戏平面坐标；Switch 不再归一化或平滑，只放置坐标并应用 X 回中及游戏边界。辅助程序与游戏 NRO 均须支持 v4；协议不变且仅调整发送端滤波时，只需更新辅助程序。旧 v3 手机连接新游戏时只保留基础图像映射。握柄高度在发送端下移 0.185，使头点下方两个脸框高度的参考手位接近默认 Forward/Dynamic 的 0.865；头部视点高度仍为 1.45。镜头 z=1 与方向键前后移动独立于手机缩放，X 同时回中头手平面位置并清除前后位移。它不是实际深度测量。

Mac 可通过 `bash tools/run_camera_macos.sh --refresh` 启动桌面游戏和纯点位窗口。默认 640 × 480 摄像头提供握柄参考位置，已连接 Joy-Con 的六轴独立提供剑姿态，不运行视觉姿态融合或显示缓冲。SDL 仅构建到当前中间目录并随程序打包，不安装到系统，也不需要 `pkg-config`。识别与输入处理在后台执行；摄像头丢失时保留最后剑柄位置，不停用手柄控制。原视觉方向模式保留为显式选项。依赖、操作、测试与限制见[摄像头输入](docs/CAMERA-TRACKING.md)。

上游源码、Godot NX、Mesa、容器和构建产物之间的关系见[构建架构与依赖](docs/BUILD-ARCHITECTURE.md)。

以深度 1 的浅克隆初始化三个上游子模块并检查选定的游戏来源；各上游远程必须能够提供 gitlink 固定的提交。即使只构建游戏，这条命令也会下载全部三个源码树：

```sh
git submodule update --init --recursive --depth 1
python3 tools/bootstrap.py
```

### 只重建游戏脚本和资源

当 `build/intermediate/current/native/mesa-return/native-program.nro` 中的原生程序仍兼容时，可以直接复用它，无需编译 Mesa 或 Godot NX。先使用固定的 Godot 编辑器并检查前置条件：

```sh
source tools/local-env.sh
python3 tools/build_game.py dev --check
```

检查不会删除文件或启动构建。要重新生成游戏产物，先确认旧游戏生成物和测试日志不再需要，然后执行：

```sh
python3 tools/build_game.py dev --clean-game
```

`--clean-game` 只清除当前目录中已有的游戏生成工程、PCK、候选 NRO 和测试日志，保留原生工作区、独立程序和 `build/final/`。这些游戏产物不存在时可省略参数；否则脚本会停止并提示。脚本检查独立程序与原生审计报告的散列、overlay 和 Mesa 来源及部分配方，然后重新组合游戏源码、导出 PCK、执行全部桌面测试并检查 RESULT，使用该独立程序组装和校验新 NRO，成功后才替换最终文件。失败时原最终 NRO 保留。不连接设备、不提交 Git，也不要求容器。`dev` 是少于 16 个 UTF-8 字节的显示字符串，不表示已发布版本。

如果独立程序或其原生审计材料已被删除，此入口会停止，须完整重建；不会从最终 NRO 反向提取程序。

**兼容性须自行确认：**程序段散列只能证明复用的是哪个程序，不能证明它对应当前原生源码或支持新资源。Godot NX、Mesa、`native/` 覆盖文件或原生构建选项有变化，或者新资源需要现有引擎没有的模块时，必须完整重建原生程序。无法确认兼容性时也应完整重建；必要时使用 `tools/audit_pck_modules.py` 和匹配该引擎的模块资料检查资源依赖。桌面测试不能替代 Switch 实机验证。

低层入口仍可单独使用：`tools/build.py` 的 `compose`、`export`、`test`、`assemble` 和 `inspect`，以及 `tools/promote_nro.py`。`assemble` 需要不含 ASET 尾部的纯程序 NRO。测试检查每组结构化结果的检查数和 failures，日志仅保存在 Git 忽略的位置。

使用 `--release` 会启用发布检查：父仓库已提交的 HEAD 必须记录来源清单指定的上游子模块提交，相关发布输入必须没有未提交修改。不使用 `--release` 时允许未提交的开发输入。验证后通过 `tools/promote_nro.py` 将当前 NRO 移至 `build/final/`，仅保留最新版 NRO，不生成 ZIP 发布包或 `.build.json`。

原生重建使用 `native/restore_engine.py`、`native/build_native.sh` 和 `native/Dockerfile`，并检查实际资源与模块基线。编译前 `native/verify_engine.py` 校验固定上游完整源码树和 overlay；含编译生成文件的工作区须先恢复干净。`tools/audit_pck_modules.py` 可检查 PCK 资源对原生模块的依赖，报告只放在 `local/` 或当前中间目录。启动诊断必须使用独立候选；CPU 计时不等于 GPU 完成、屏幕扫描或听觉输出时间。

### 从当前源码完整重建

macOS 需要已安装的 Apple Container CLI、主机 Python 3.12+ 和固定的 Godot 编辑器。先初始化全部子模块，再从仓库根目录执行：

```sh
source tools/local-env.sh
bash tools/rebuild_switch.sh dev
```

上述命令只在 `build/intermediate/current/` 不存在时开始新一轮；目录已存在时会停止，不会自动清理。只有确定要开始完整重建、并已处理需要保留的内容时，才使用 `bash tools/rebuild_switch.sh dev --clean`。该参数在前置检查之后、构建开始之前删除整个 `build/intermediate/current/`，包括已编译的 Mesa、引擎、PCK、日志以及放在其中的 NRO；不删除容器依赖镜像或 Switch 上的文件。之后会从源码重新编译 Mesa 和引擎，可能耗时很长，即使依赖镜像已缓存也是如此。仅修改脚本或资源时可使用上文的快速构建，先确认已有原生程序兼容；快速构建只需用 `--clean-game` 清理旧游戏产物，不删除原生工作区。流程不复用旧游戏 NRO 或预编译的原生程序。

入口使用 `native/mesa26/Containerfile`，基于固定的 Linux/amd64 devkitPro 镜像生成 `opensaber-native:current`。首次准备环境需要网络，在 Linux 镜像内安装固定的 Python 构建依赖，不在 macOS 安装软件。后续可复用依赖镜像缓存，但每一轮都从当前源码工作区编译 Mesa 和引擎。若脚本启动了 Apple Container 服务，会在退出时停止；原本已运行的服务保持运行。依赖镜像保留供下次构建使用。

执行顺序为：检查来源选择、准备容器、导出固定 Godot NX 与 Mesa 子模块、应用并校验 overlay 和 Mesa 补丁、校验工具链、编译 Mesa、准备 SDK、编译并审计引擎、组装/导出/测试游戏 PCK、组装并检查 NRO。任一步骤失败都会停止流程。原生源码与中间文件位于 `build/intermediate/current/native/`，各阶段日志位于 `build/intermediate/current/logs/`。

检查通过后最终产物移至 `build/final/OpenSaber.nro`，原生审计结果位于同一当前目录的 `native/mesa-return/NATIVE-CHECK.json`。流程检查 ELF/NRO 一致性、链接库、原生模块、完整字体及桌面测试的结构化结果；这些检查不代表 Switch 启动或游玩验证。部署是检查完成后另行明确要求的步骤；重建脚本不会连接设备，也不会创建 Git 提交。

仍可单独使用各阶段入口排查问题：`native/restore_engine.py`、`native/mesa26/prepare_source.py`、`build_mesa.sh`、`prepare_sdk.py` 和 `build_engine.sh`。这些是流水线中的阶段，不能代替容器环境准备。原生工作区出现编译生成文件后，再次重建应开始新一轮。

明确要求部署到 Switch 后，先退出游戏并开启设备的 FTP 文件服务。用临时文件名上传已验证的 NRO，完整读回并核对大小与 SHA-256，再替换约定的应用 NRO 路径并再次读回校验；最终校验成功前保留原文件。之后仍须在 Switch 上检查启动与游玩，FTP 读回只证明文件传输正确。设备地址和传输日志仅保存在 Git 忽略的本地目录。

Godot NX 是基于固定 Godot 提交增加 Switch 平台支持的引擎分支；Mesa 是提供 OpenGL ES/EGL 等图形 API 和驱动实现的独立组件，Godot NX 通过它访问 Switch 图形硬件。`native/mesa26/` 是项目的 Mesa 26 构建配方和补丁，外部来源锁定在 `native/source-locks/mesa-switch.json`；只有按该方案重建时才需要这些源码和工具。普通 devkitPro 原生构建可以不指定 Mesa 26 prefix。现有 NRO 已包含其原生程序，不依赖本地源码目录来运行。

## 在 Switch 上启动游戏

将 `build/final/OpenSaber.nro` 放到 SD 卡的 `/switch/OpenSaber/OpenSaber.nro`（Switch 路径为 `sdmc:/switch/OpenSaber/OpenSaber.nro`）。以下操作以设备已经具备可用的 Atmosphère、hbmenu 和相应启动环境为前提；本项目构建命令只生成 NRO，不创建 HOME 图标。

### 完整应用模式启动（游戏模式）

1. 回到 HOME，选中一个已安装、可以正常启动的游戏。
2. **按住 R，再按 A 启动游戏**；如出现用户选择，继续按住 R，直到进入 hbmenu 后再松开。
3. 确认 hbmenu 没有显示 `Applet Mode`，进入 OpenSaber 目录，选择 OpenSaber 启动。

这是 title takeover（借用已安装游戏入口启动 hbmenu），不是按住 R 打开相册。若设备修改过启动按键，以其 `atmosphere/config/override_config.ini` 为准。默认覆盖配置见 [Atmosphère 配置模板](https://github.com/Atmosphere-NX/Atmosphere/blob/master/config_templates/override_config.ini)。

### 相册入口

在 Atmosphère 默认配置下，从 HOME 打开相册会进入 hbmenu，再选择 OpenSaber。但这个入口属于 **Applet Mode（小程序模式）**，资源额度与完整应用模式不同，不能把它当作上述游戏模式。本项目不以相册模式作为完整游戏的运行验证标准；游玩请使用完整应用模式或已验证可用的 HOME 转发器。若相册显示照片，检查设备已有的覆盖配置，不要假定所有设备使用相同按键。

### 创建 HOME 桌面快捷方式

快捷方式是指向 SD 卡 NRO 的 **forwarder（转发器）**，不是把游戏完整打包进图标。可使用外部转发器工具；例如在自行准备好 [NTON 所需环境](https://github.com/rlaphoenix/nton#readme) 后，从工程根目录执行：

```sh
nton build build/final/OpenSaber.nro --sdmc "/switch/OpenSaber/OpenSaber.nro"
```

按工具说明将生成的转发器 NSP 安装到支持它的设备环境，之后在 HOME 选择 OpenSaber 图标启动。此步骤独立于项目构建与 FTP 上传，上传 NRO 本身不会生成图标；仓库不提供转发器安装器，也不自动准备其依赖或修改设备配置。

快捷方式创建后，NRO 必须继续保留在上述路径。后续更新退出游戏后替换同一路径的 NRO 即可；更改路径则需要重新创建指向新路径的快捷方式。转发器与系统版本的兼容性须按所用工具说明确认；无法启动时，先用完整应用模式检查 NRO 本身。

### 数据目录

Switch 的 `user://` 固定映射到 SD 卡根目录 `sdmc:/OpenSaber/`：设置、成绩、游玩记录和手柄配置位于此目录，歌曲位于 `Songs/`，诊断位于 `Diagnostics/`，原生早期启动日志为 `launch.log`，缓存位于 `cache/` 或引擎自身的缓存子目录；下载临时文件使用 `temp/`、局域网导入使用 `LanImport/`。桌面版使用系统用户数据目录中的 `OpenSaber`，不使用 SD 卡路径。

## 数据、版权与声明

导入的歌曲位于 Switch 的 `sdmc:/OpenSaber/Songs/`。删除歌曲目录前先退出游戏。用户日志、账号资料、设备密钥、未知 NSP 残留和未授权第三方音乐不得进入源码或发布包。项目不会自动修改设备安全配置、获取密钥或安装软件；设备端转发器可用不代表完整 NSP 已获平台认证。

Open Saber 上游采用 MIT 许可。项目参考了 OpenSaberPlus 的 V4 索引转换思路并保留其 MIT 许可；它不是固定游戏上游，也不是运行时依赖。Godot、字体、原生库和原创歌曲各有相应声明，归属及待核实事项见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。项目自有代码尚未选定统一的仓库级许可证，不能从第三方许可证推定。

Portable PCK 导出将保留的版权与许可文本写入游戏包内的 `licenses/`。这不代表尚未核实的资源已获授权，也不代表 Mesa 26 逐组件版权声明已经齐全；分发限制见第三方声明。已有 NRO 在重新构建前不会改变。
