# Open Saber Switch 本地源码交接

历史接手基线：0.3.8-controls，2026-10-24。当前候选及设备状态见下节。

这是一份源码与工程交接，不是新的运行包。稳定主线、启动诊断 WIP 和 NSP Builder4 已分开。原生引擎可以复用已有 0.3.8 NRO，脚本/资源修改不必重新编译引擎。完整原生重建入口也已保留。

## 先看当前真实状态

- 2026-10-25 当前本地候选 `0.3.14-intro2` a2（源码及验证记录已纳入本轮提交，已通过 FTP 更新）：视频首尾各 0.4 秒平滑淡入/淡出黑色，原声音量同步过渡，最后完整显示黑场帧再进入主界面。保持 intro1 的单一原引擎 Logo、视频比例/480px 最大高度/24px 圆角；实际图像在黑色遮挡后完成首帧绘制再启动声音与渐变，避免透明物体被裁剪导致编译移到播放中。已通过实际 PCK 的片头、预览音乐和预热三组回归、桌面 OpenGL 画面/黑场帧校验、canonical 资源及完整字体核对、严格模块审计。包为 `build/OpenSaber-0.3.14-intro2-a2.nro`，证据 `evidence/INTRO2-VALIDATION.json`。已更新 `/switch/OpenSaber/OpenSaber.nro` 并回读 SHA 校验；SD 卡保留 `OpenSaber-before-intro2-20261025-142016.nro.bak`，本地备份及传输报告位于 ignored `build/intro2-device-update/`。新版真机效果待验收。
- 2026-10-25 当前开发 `0.3.13-intro1` a4（源码随 intro2 一并提交，已电脑预览并按用户要求更新 Switch）：仅保留引擎原有静态启动图，不再额外显示第二个 Logo；进入游戏脚本后直接播放用户提供的约 4.906 秒片头及原声。视频保持原比例、居中，720p 下最高 480px、24px 圆角，结束后进入主界面并在实际绘制后开始预览音乐。原 3D Splash 在 compose 中移除，片头全程用黑底 2D 遮挡并禁用 3D 绘制，避免露出舞台。既有引擎禁用 Theora，采用现有 JPG/WAV 模块、后台线程按需解码、一张图像待上传及一张纹理，未重编原生。素材转换入口 `game/tools/prepare_intro.py`，素材哈希见 `game/adapter/intro/SOURCE.json`。已通过 FTP 更新 `/switch/OpenSaber/OpenSaber.nro` 并回读 SHA 校验；SD 卡备份为 `OpenSaber-before-intro1-20261025-135922.nro.bak`，本地备份及传输报告在 ignored `build/intro1-device-update/`，本次真机运行效果待用户查看。当前电脑预览 PCK 为 `build/game-0.3.13-intro1-a4.pck`；a1/a2/a3 为已淘汰中间候选，不应更新设备。证据 `evidence/INTRO1-PREVIEW-VALIDATION.json`，不是 Switch 性能验收。
- 2026-10-25 当前本地候选 `0.3.12-menu3`（源码及验证记录已纳入本轮提交）：歌曲列表初始化只记录选择；预览加载/播放等待启动 Splash 移除、TV 菜单就绪并完成一帧绘制后执行，始终使用最新选择。已通过实际 PCK 的启动预览、菜单预热、输入和诊断四组回归，以及桌面 OpenGL 的播放/绘制顺序检查；106 个脚本与 compose 一致，完整原始 CJK 字体和严格模块审计通过。沿用 `engine-start1` 程序。包在 `build/OpenSaber-0.3.12-menu3-switch.zip`，证据为 `evidence/MENU3-VALIDATION.json`。FTP 当前拒绝连接，尚未更新设备；新版真机效果未验收。
- 2026-10-25 后续候选 `0.3.11-menu2`：当前 canonical 已更新，源码、测试和接入记录已纳入本轮版本提交。已通过 FTP 更新 `/switch/OpenSaber/OpenSaber.nro` 并回读 SHA 校验；SD 卡保留 `OpenSaber-before-menu2-20261025-132802.nro.bak`，本地备份在 ignored `build/menu2-device-update/`。复用同一 `engine-start1` 程序 SHA，修正首页两块面板的上下对齐和实际边框线宽；真实材质/粒子预热在选歌菜单按完成绘制逐批执行，Play 未就绪时留在当前菜单显示状态，B 取消只撤销待播放歌曲。此引擎的 GLES 编译/链接仍为同步，分批不是后台编译，单批仍可能卡顿。
- 背景问题：本次真机日志未出现 shader/脚本错误。只读取回的五份实际谱面中，两份主要使用当前解析器不支持的 event-box 灯光；旧逻辑只要 basic 事件非空就关闭全部舞台，无法识别的事件随后又被忽略。新 `stage_lighting.gd` 只关闭有可播放灯光事件的通道，其余保留原无灯光谱面的背景；用户关闭 events 时仍尊重设置。有旧式灯光的通道仍执行原明灭事件，没有实现新版灯光编排。这是可在源代码和本地回放复现的兼容问题，不足以排除其他 Switch GPU 现象，也不能说是新引擎导致。
- `menu2` 校验：106 个 PCK 脚本与生成源码一致、原始完整 CJK 字体校验通过，严格模块审计无阻断项；12 组桌面回归通过，另有菜单等待/布局/五份实际谱面 OpenGL 回放和截图。粒子生命周期首次运行有一项到期时序失败，未改代码的独立复跑九项通过，保留记录。结果见 `evidence/MENU2-VALIDATION.json`；用户原始日志和谱面只在 ignored `build/start2-device-evidence/`，不进入源码交付或游戏包。Switch 新版运行验收仍未完成。
- 2026-10-25 上一版 `0.3.10-start1`：修复前检查点为 `5f0e621`，后续修复及接入记录随本轮源码提交保存。云端已编译返回 `engine-start1`，本地复核分卷/源码/工具链记录、ELF 与 NRO 三个载入段及完整模块集合后，使用 portable `assemble` 与最新游戏 PCK 合成。已通过 FTP 更新 `/switch/OpenSaber/OpenSaber.nro`，上传后回读 SHA 一致；本机和 SD 卡均保留旧 motion5 备份。此次更新后的真机启动和性能尚未验证，不能把文件传输成功当作运行验收。接入证据见 `native/evidence/ENGINE-START1-INTEGRATION.json`。
- 新引擎功能改动为 NX 跳过未参与绘制的默认 shader 构造期绑定，另含 `NATIVE_STARTUP_FIX_1` 标记及只读 `get_render_status()`。首次进歌的实际材质/粒子预热、加载阶段和真实帧耗时在游戏脚本层。PCK 的 105 个脚本与当前 canonical compose 完全一致，既有 11 组回归和桌面 OpenGL 专项通过；新引擎与实际 PCK 的严格模块审计无阻断项。云端构建交接入口见 `native/cloud-build/HANDOFF.zh-CN.md`；本机没有安装 Docker/交叉编译工具链。
- 当前游戏：固定 Open Saber 原场景/玩法主体，Switch 输入适配、原舞台、在线 BeatSaver、默认关闭的本地上传、原创三曲六谱。不是原 VR 的完整等价移植。
- 0.3.8：默认动态肩高；仅歌曲播放/歌曲暂停时 Y 循环“动态肩高 → 实验加速度高度 → 原肩轴”。L/R 分别立即归位，不要求静止；A 确认、B 取消。切模式清估计与扫掠历史。
- 动态肩高：朝向驱动，最多 8cm。第三模式是真实 acceleration 数据的受限短窗竖直辅助，不是 6DoF；后台自然片段建立参考，不保证绝对静止；250ms 积分、最多300ms保持后回中。纯平移不触发切击，虚拟位移不奖励原 VR 挥臂距离分。
- 中文仅歌名/谱师元数据显示，完整 Noto CJK SC 字体，不汉化界面、不加输入法。底部操作说明仅歌曲暂停显示；分数/连击/必要状态不隐藏。
- 粒子生命周期已修：被池化方块禁用后效果仍独立消退；reset 不再 restart；退出/重玩清理。云端复现负对照与修补回归通过，未获得最新真机效果确认。
- 音频：原生 0.3.4-audio1 队列补丁已包含；没有改变采样率、延迟或PCM。本地/在线歌曲不连续的真机问题不能标为已解决。
- NSP：Builder4 可在用户设备生成并安装，但 HOME 拒启动，实际日志为 2009-0011 InvalidAcidSignature，发生于创建进程之前。结构检查、外层哈希、安装成功不等于平台 ACID 认证。不要再盲发 Builder5 或重复重装。
- HOME 后续选择（2026-10-25）：用户已接受设备端转发器，游戏保留在 `/switch/OpenSaber/OpenSaber.nro`，不再要求完整游戏内置 NSP。已准备 `build/OpenSaber-HOME-setup-20261025.zip`，含新版 OpenSaber、Sphaira 1.0.8 和仅启用 ldr/noacidsigchk 的兼容组件，共 5 个 SD 文件。用户开放 FTP 后，两个 NRO 已上传校验；兼容写入最初被自动审批拒绝，用户随后明确回复“允许这项系统兼容修改”。三项兼容文件现已上传并读回 SHA 校验，启动标记最后写入；其他 15 项关闭，原有 hbmenu.nro 未变，package3 未改。用户随后确认“已经创建，并且启动了”，按当前 HOME 转发器操作上下文记录为用户报告的真机 HOME 启动成功。未另行读取重启后的 sys-patch 日志或核对菜单替换状态；成功范围不扩展到整曲、音频或性能。兼容项影响整个系统加载器。
- TV 全手柄 UI 尚未完整实现，部分在线、结算和弹窗操作仍依赖触屏。BeatSage/YouTube 和替代角度评分按用户选择暂缓。

## 包内容与解压

两个 ZIP 都解压到同一父目录，合并得到 Open-Saber-Switch-Source。主源码包与字体包没有重叠文件，无需运行合并脚本。

```sh
mkdir -p saber-source
unzip Open-Saber-Switch-0.3.8-source-core.zip -d saber-source
unzip Open-Saber-Switch-0.3.8-source-cjk.zip -d saber-source
cd saber-source/Open-Saber-Switch-Source
python3 tools/verify_source.py
```

包括：
- game/adapter：唯一当前 Switch 适配源码。
- game/tools/compose.py、restore_catalog.py、restore_haptics.py：对固定上游的小范围生成式补丁。
- game/upstream：构建需要的固定上游源码/舞台/材质/许可资源子集。未收录未获再分发许可的原示例歌曲、Android构建输出、原不安全上传器和暂缓服务，不是假装完整 upstream checkout。
- game/baseline-rev3：仍需复用的六轴基础脚本、原创谱面、导出预设；旧重复 WAV 已移除，实际音乐来自 game/clean_audio。
- game/clean_audio：与发布版相同的三首自制干净PCM；保留生成脚本与来源说明。
- game/adapter/fonts：第二ZIP中的完整SC字体、OFL许可及来源；不是只覆盖现有标题的子集。
- game/tests/controls038：当前实际PCK回归入口；其他 tests 为历史/专项测试，先读其预期基线。
- native/overlay：以已发布原生 0.3.4-audio1 为基础的20文件完整覆盖层；当前开发树已加入 `0.3.10-start1` 候选改动，不能再把重建产物当作原发布 ELF。`OVERLAY-SHA256.json` 校验当前 canonical，历史发布程序 SHA 保持原记录。
- native/cloud-build：当前引擎候选的独立云端交接、构建和产物校验入口；云端返回纯程序 NRO/ELF，本地使用 portable `assemble` 与游戏 PCK 合成。
- work-in-progress/startup-diagnostics：独立诊断候选，不属于发布版。
- nsp-builder4：完整构建器源码与依赖源码、所需小元数据；不含大体积游戏NSO/PCK，提供从游戏ELF/PCK准备输入的方法。
- evidence：本交接的全新生成、导出、脚本回放和封装验证，不是设备证明。

不包括：引擎完整公开上游归档、Godot编辑器、devkitPro工具链镜像、ELF/map、运行NRO/PCK、用户下载的第三方歌曲、设备密钥、身份信息、用户原始日志、真实用户NSP或未知填充残留。公开依赖见下文。NSP vendor 的 rsa_keys.h 是上游公开自签测试材料，不是任何设备密钥，也不能产生平台ACID签名。

## 固定版本和身份

- Open Saber：https://github.com/leandrodreamer/BeepSaber/tree/64200ad3572b634ae57159e234e87b5e3e5d96eb
- Godot NX：https://github.com/Decryptu/godot/tree/1467fbb330a5085e09f7abdbe308d6dd0e117957
- NX codeload tar.gz SHA256：dee5146c00889d9d872e37eaa5f011739b13ab18d7cd6bf9040e44fe49cf1341
- 编辑器：官方 Godot 4.8-dev7，Godot源码commit c971f93e7e76b0ef919bf6009e7b868bea04db7f。下载对应 macOS universal 版及官方校验文件：https://github.com/godotengine/godot-builds/releases/tag/4.8-dev7
- 工具链：devkitpro/devkita64:20260219，已用 linux/amd64 manifest digest sha256:82575ea78651b530b2e232bb3799cfd1fe331514e053d5f724bb4b28191fb79d。
- devkitA64 r29.2-1 / GCC15.2.0；binutils2.45.1-2；newlib4.6.0.20260123-4；libnx4.12.0-1；switch-tools1.13.1-1；SCons4.10.1。
- 发布基线为 stock switch-mesa20.1.0-5、switch-libdrm_nouveau1.0.1-2，不是实验Mesa缓存。完整版本/静态库SHA见 work-in-progress/startup-diagnostics/TOOLCHAIN-PORTLIBS-PROVENANCE.json。
- 已交付0.3.8 NRO：68,593,520B，SHA256 1789cf568196bbf3df0c295e7052ebffe589fa1ced2b97d69bf7935cb88db6d4。
- 其原生程序段：41,508,864B，SHA256 f73ed63b78cab30003117f082759b08b61707e0a50b32d1ed6cbfea7cb9f5132。
- 其PCK：27,059,360B，SHA256 ddcceaa123b0180f519a6ec5a5fd9b8946ba993040d8abb847bd70d2fa81ae59。
- 发布原生ELF SHA256 a8751a364ada8161f65654da8354f45f4e6788759a3242dbe67baad6a762b694，BuildID 1ef769824f3bb52a6b9d4015608fdf6a0b8b042a。
- 新原生候选 `engine-start1`：程序 NRO SHA256 `c6b5f7e811865e6a8028eab94ac4718eb612533dcaa37a66b338885b9a9ae6ba`，ELF SHA256 `dbc05e50db7571100c253b62f9b781bc770fe4777f5bce5b0e1d4861c673f185`，BuildID `5ce27e359e4dbef67004ac6cc407686cabd0e49a`。本地保存在 `build/engine-start1-return/engine-start1/`；这些身份属于新候选，不能沿用旧发布版的真机状态。

原交接时 Mac 流程未实跑；当前本机已完成 portable compose/export/test/assemble/inspect。新原生程序由云端固定 Linux 工具链编译，本机仅接收校验和封装。桌面运行及 Docker ARM 模拟都不是 Switch 模拟。

## 路线一 修改游戏 不重编原生引擎

当前 `engine-start1` 的后续脚本修改，应复用 `build/engine-start1-return/engine-start1/native-program.nro`，用 `assemble` 与新 PCK 合成。不要用下面绑定旧 0.3.8 NRO 的历史 `repack` 快速路径制作新启动修复版本，否则会重新带回旧引擎。新引擎接入命令见 `native/cloud-build/HANDOFF.zh-CN.md` 的本地接续部分。

要求 Python3.12+、官方4.8-dev7编辑器和已经下载的准确0.3.8游戏NRO。这里的NRO是游戏，不是NSP生成器。

```sh
export GODOT="/Applications/Godot.app/Contents/MacOS/Godot"
"$GODOT" --version
python3 tools/build.py compose
python3 tools/build.py export --godot "$GODOT"
python3 tools/build.py test --godot "$GODOT" --pck build/game.pck
python3 tools/build.py repack \
  --base-nro "/绝对路径/Open-Saber-Switch-0.3.8-controls.nro" \
  --pck build/game.pck --output build/Open-Saber-local.nro \
  --version 0.3.8-local
python3 tools/build.py inspect build/Open-Saber-local.nro
```

GODOT必须指向实际可执行文件；若App名称不同请调整路径。不要自动关闭Gatekeeper或绕过系统安全警告。首次导入可能先出现缓存未生成的资源提示，最终以实际PCK测试结果为准。

重要：不能只调用Godot的 --export-pack 就交付。中文字体使用 load_dynamic_font 读取原始OTF，通用导出会只保留导入资源，漏掉该原文件。本入口在导出后补入完整OTF并校验SHA，实际包内中文测试必须通过。不要把“编辑器内中文正常”当打包验证。

本入口仅调用 verify_nro.py、patch_arm_pack035.py 的低层解析函数。它们原来的CLI属于旧版本一次性工具，不能直接用于0.3.8。新入口独立绑定当前NRO/原生SHA、校验PCK和RomFS，输出拒绝覆盖，报告标注 hardware_verified=false。

2026-10-25 起，portable 入口的 NRO 与 NSP 游戏显示名统一为 `OpenSaber`，共用 `game/packaging/icon.jpg`。图标来自固定上游 `game/data/beepsaber_logo.png` 的原有 256×256 OPEN / SABER 标识，仅转为 JPEG；重封装不再继承旧 NRO 的通用方块图标。历史 Builder4 输入与审计记录保留原样，新 NSP 输入通过 `nsp-prepare` 生成。此项只改外层显示元数据，不改游戏 PCK 或原生程序，也不表示 HOME 启动已经通过。

增量：修改 game/adapter 或 game/tools/compose.py 后，生成新目录和新输出名。例如：

```sh
python3 tools/build.py compose --output build/project-next
python3 tools/build.py export --project build/project-next --output build/game-next.pck
python3 tools/build.py test --pck build/game-next.pck
python3 tools/build.py repack --base-nro "/绝对路径/原0.3.8游戏.nro" \
  --pck build/game-next.pck --output build/Open-Saber-next.nro --version 0.3.8-next
```

不需要重新下载字体或工具链，不需要重新编译引擎。版本文本必须短于16个UTF-8字节。不要修改生成工程后忘记同步回canonical；也不要直接改上游基线。

## 路线二 从原生源码重建

首次需要下载约672MB压缩的官方工具链镜像以及固定Godot源码；最终构建目录还会更大。Apple Silicon上可用Docker的linux/amd64模拟，速度/内存成本较高，本项目未在Mac Docker实际运行。官方标签另有arm64镜像，但本项目没有验证该镜像，不可称位级等价。

```sh
python3 native/restore_engine.py
docker build --platform linux/amd64 -f native/Dockerfile -t open-saber-build:038 .
docker run --rm --platform linux/amd64 -v "$PWD:/src" -w /src \
  open-saber-build:038 bash native/build_native.sh
```

restore_engine只下载并核固定归档和overlay，不执行上游脚本；拒绝覆盖已有engine目录。真正编译发生在后续命令。Dockerfile只在容器层补python3-venv/pip/cryptography和liblz4，固定SCons4.10.1，不更新devkitPro工具链；这些宿主辅助Debian包按仓库解析，未承诺其位级固定。Docker安装/许可由本地操作者处理，本交接不会安装软件或连接设备。

模块参数完整见 native/build_native.sh。CSG、Noise、FreeType、TextServerAdvanced必须保留；RenderingDevice关闭、使用OpenGL Compatibility。曾因漏Noise导致启动失败，不能仅凭完整版桌面Godot测试通过就省略原生模块审计。工具链必须包含完整portlibs，不能只装gcc/libnx；NX链接仍引用部分被关闭Godot模块对应的第三方库。

编译成功后在同一容器内用官方elf2nro生成不带资源的程序NRO，然后在宿主Python封装：

```sh
# 容器内 /src；不连接设备
/opt/devkitpro/tools/bin/elf2nro \
  native/engine/bin/godot.nx.template_release.arm64.elf build/native-program.nro
# 宿主，在源码根目录
python3 tools/build.py assemble --program-nro build/native-program.nro \
  --pck build/game.pck --output build/Open-Saber-native.nro --version 0.3.8-native
```

该ELF/程序NRO不是macOS可运行程序。完整引擎增量构建复用 native/engine 中的对象文件，再运行同一构建脚本即可。编译路径、宿主和依赖不同可能改变ELF哈希，不能自动继承旧BuildID或真机状态。

## 测试与本次交接验证

- 全新目录compose后，102个包内游戏GDScript与已交付0.3.8逐字节一致。
- 全新Godot导出、原始字体补入、PCK解析、NRO重封装成功；原生程序段SHA保持不变。新导入资源/UID可使PCK哈希不同，不承诺重新导出的PCK位级相同。
- 实际新PCK：Y输入22项、中文/显隐45项、加速度接入15项、原场景碰撞/切模式保护111项、粒子9类、7个增量依赖脚本加载通过。
- test入口解析RESULT JSON，不只看退出码；缺结果、零检查、failures非空均拒绝。云端无音频设备的警告不构成真实听感测试。
- 更完整原生模块审计源在 game/preflight；旧报告含绝对构建路径和历史哈希，仅作历史证据，更新ELF/PCK后应重建对应严格报告。Mac完整版编辑器不能覆盖NX裁剪模块。
- 可先用 --dry-run 查看 compose/export/test 命令。测试状态写入隔离临时HOME，不使用现有游戏存档。

## 慢启动 独立WIP

2026-10-25 的原设备日志显示默认场景 shader 构造期绑定约 20.35 秒，发生在 boot splash 之前；首 iteration 另约 6.35 秒。固定源码审计及旧 PCK 复现确定了未用于绘制的构造期绑定和隐藏 Track 导致预热失效。原排查证据已纳入 `5f0e621`；后续修复现已云端编译、本地合包并更新设备，最新状态见本文开头。详细阶段数值和旧/新候选边界见专项 HANDOFF，实际省时尚待新版本真机运行确认。

work-in-progress/startup-diagnostics/HANDOFF.zh-CN.md 是专项入口。第一阶段原生诊断已编译成功，ELF SHA256 6742603c96d51ba687aad73d346395873311da6d0869e34e0c6758add6e0aa45，BuildID 4b611610abccf0fe9c8f0ab00fe8897ffd454a58；没有Switch运行、没有提速结论，也没有替换发布版。

它增加PCK setup/主场景load/instantiate、shader状态查询与checkpoint自身I/O计时，脚本侧增加字体/菜单/首draw时序。第二阶段IO/EGL提案未应用、未编译。必须先测同会话真实阶段耗时，不把埋点当修复，不盲开所有shader variants同步预编译。

专项直接导出的诊断PCK曾因缺原始OTF失败，保留失败证据；本次通用便携export入口已补上这一步。若接入专项脚本overlay，应在canonical适配/compose中应用后，重新走本入口导出和测试。两份native overlay是替代关系，不可重复叠补丁。

## NSP Builder4 独立工程

不要把它当可用NSP交付。其已修复文件备份冲突、HandleTable保留位、RomFS显式零填充和禁止越EOF写洞；此前真实HOME在平台ACID验证处失败。单纯改title ID/SDK/权限、换forwarder、自己生成RSA或取得AES header key均不能制造平台签名。用户已明确 `20.2.0 AMS 1.9.2 | S`、经 Payloads 启动 fusee；其他能启动的是普通游戏包，失败的 Open Saber NSP 已删除。用户最初要求保持系统原样。2026-10-25 经 HTTP 只读核对，package3 与官方 AMS 1.9.2 发布文件逐字节一致，当时 sys-patch 配置目录为空、标准组件目录不存在。用户随后已单独明确授权仅启用 ACID 兼容项的三文件修改，现已通过 FTP 写入并校验，用户随后报告 HOME 入口已创建且成功启动。这项授权不涵盖其他补丁、固件替换或设备密钥。封装侧复查与当前状态见 [nsp-builder4/AMS192-FUSEE.zh-CN.md](nsp-builder4/AMS192-FUSEE.zh-CN.md)，不要重复询问已授权的这三项操作，也不要扩大修改范围。

nsp-builder4/README-HANDOFF.md 给出完整源码构建入口、五个输入的准备方法及可执行/历史测试区分。没有包含真实设备密钥、真实NSP或个人日志。公开测试数据只能验证结构，产生的公开向量NSP不可安装。

## 日志与歌曲数据

- 原生每次启动日志：sdmc:/switch/godot_nx_launch.log；引擎输出：sdmc:/switch/godot_nx.log。
- 用户目录：sdmc:/config/GodotNXProbe/；项目数据在其 OpenSaber/ 下。下载/导入歌曲：sdmc:/config/GodotNXProbe/OpenSaber/Songs/每首目录/Info.dat。
- 外部清理歌曲应先退出游戏，只删对应 Songs/子目录，不删整个config。内置三曲在PCK的res://songs，不受上述删除影响。
- 新启动WIP另写 user://startup-summary.json，即用户目录下同名文件；已发布0.3.8不含该专项新增文件。
- 系统在进程创建前拒绝时可能没有游戏日志；此前相关证据来自 atmosphere/erpt_reports。崩溃可另有 atmosphere/crash_reports。不要上传整张SD、keys、PRODINFO或账号材料。

## 接手顺序

1. 解压两源码ZIP并校验；先复现主线PCK和测试，再做一项小改验证本地循环。
2. 保持当前原生程序段做控制/UI修正；需要原生改动时才编译Linux工具链。
3. 启动慢先合入独立诊断候选并采一次完整同会话日志。不要先改字体/删效果再猜加速来源。
4. 音频看原生队列与真实连续性；云端PCM波形无断块不等于Switch声音正常。
5. NSP先明确已有加载环境兼容条件。平台签名不解决前，不把结构测试通过标为HOME可运行。
6. 完整TV手柄UI、短挥漏切、加速度参考误差和视觉反馈真机状态仍需逐项验证。不要暗改计分或宣称六轴等于VR位置追踪。

后续上游同步：固定上游新建独立目录，按compose的断言逐项审查diff，再生成新项目。不要直接覆盖当前固定基线或把整个游戏重写。所有许可证随再分发产物保留。
