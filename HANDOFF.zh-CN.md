# Open Saber Switch 本地源码交接

基线：0.3.8-controls，2026-10-24。面向接手的本地开发者或 coding agent。

这是一份源码与工程交接，不是新的运行包。稳定主线、启动诊断 WIP 和 NSP Builder4 已分开。原生引擎可以复用已有 0.3.8 NRO，脚本/资源修改不必重新编译引擎。完整原生重建入口也已保留。

## 先看当前真实状态

- 当前游戏：固定 Open Saber 原场景/玩法主体，Switch 输入适配、原舞台、在线 BeatSaver、默认关闭的本地上传、原创三曲六谱。不是原 VR 的完整等价移植。
- 0.3.8：默认动态肩高；仅歌曲播放/歌曲暂停时 Y 循环“动态肩高 → 实验加速度高度 → 原肩轴”。L/R 分别立即归位，不要求静止；A 确认、B 取消。切模式清估计与扫掠历史。
- 动态肩高：朝向驱动，最多 8cm。第三模式是真实 acceleration 数据的受限短窗竖直辅助，不是 6DoF；后台自然片段建立参考，不保证绝对静止；250ms 积分、最多300ms保持后回中。纯平移不触发切击，虚拟位移不奖励原 VR 挥臂距离分。
- 中文仅歌名/谱师元数据显示，完整 Noto CJK SC 字体，不汉化界面、不加输入法。底部操作说明仅歌曲暂停显示；分数/连击/必要状态不隐藏。
- 粒子生命周期已修：被池化方块禁用后效果仍独立消退；reset 不再 restart；退出/重玩清理。云端复现负对照与修补回归通过，未获得最新真机效果确认。
- 音频：原生 0.3.4-audio1 队列补丁已包含；没有改变采样率、延迟或PCM。本地/在线歌曲不连续的真机问题不能标为已解决。
- NSP：Builder4 可在用户设备生成并安装，但 HOME 拒启动，实际日志为 2009-0011 InvalidAcidSignature，发生于创建进程之前。结构检查、外层哈希、安装成功不等于平台 ACID 认证。不要再盲发 Builder5 或重复重装。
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
- native/overlay：已发布原生 0.3.4-audio1 的20文件完整覆盖层。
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

Mac流程未在Mac实跑。云端已实际运行下面的便携Python入口、重新生成/导出资源与NRO，并验证原生程序段完全不变。Docker ARM模拟不是Switch模拟。

## 路线一 修改游戏 不重编原生引擎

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

work-in-progress/startup-diagnostics/HANDOFF.zh-CN.md 是专项入口。第一阶段原生诊断已编译成功，ELF SHA256 6742603c96d51ba687aad73d346395873311da6d0869e34e0c6758add6e0aa45，BuildID 4b611610abccf0fe9c8f0ab00fe8897ffd454a58；没有Switch运行、没有提速结论，也没有替换发布版。

它增加PCK setup/主场景load/instantiate、shader状态查询与checkpoint自身I/O计时，脚本侧增加字体/菜单/首draw时序。第二阶段IO/EGL提案未应用、未编译。必须先测同会话真实阶段耗时，不把埋点当修复，不盲开所有shader variants同步预编译。

专项直接导出的诊断PCK曾因缺原始OTF失败，保留失败证据；本次通用便携export入口已补上这一步。若接入专项脚本overlay，应在canonical适配/compose中应用后，重新走本入口导出和测试。两份native overlay是替代关系，不可重复叠补丁。

## NSP Builder4 独立工程

不要把它当可用NSP交付。其已修复文件备份冲突、HandleTable保留位、RomFS显式零填充和禁止越EOF写洞；真实HOME仍在平台ACID验证处失败。单纯改title ID/SDK/权限、换forwarder、自己生成RSA或取得AES header key均不能制造平台签名。用户环境的AMS版本/启动方式仍未知，不要自行改CFW安全策略。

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
