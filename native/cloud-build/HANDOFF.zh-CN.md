# OpenSaber 引擎启动修复：云端构建交接

日期：2026-10-25。候选标识：`engine-start1`；对应本地游戏候选：`0.3.10-start1`。

## 任务与分工

请使用本包内已经修改好的 canonical 原生源码，构建 Switch Godot 运行时，并交回纯程序 NRO、ELF 和构建证据。本地开发端负责把它与最新游戏 PCK 合成最终 `OpenSaber.nro`，保留显示名和项目图标，再处理设备替换。

本包可独立恢复引擎和构建，不依赖原云端工作区、旧游戏 ZIP 或本地游戏资源。若原 Dot 环境仍保留完全一致的工具链，可以复用工具链；请在新目录恢复源码，避免旧对象文件、诊断实验或游戏资源混入。

本次功能修复只针对游戏 Logo 出现前的启动耗时。首次进歌的预热修复已在本地 GDScript 层实现；不需要云端重新修改游戏、导出 PCK、制作 NSP 或联系 Switch。

## 已有证据与修改范围

设备启动日志中，`gles.scene.default_shader.bind.begin` 到 `.returned` 约 20,345.880 ms，位于 boot splash 之前。此值沿用旧日志的 19.2 MHz tick 换算，含区间内日志成本；不是严格隔离的纯 GPU 时间，也不是承诺可节省的时长。

固定引擎全文检索确认 `scene_globals.shader_default_version` 仅用于创建、构造期绑定和释放。实际绘制绑定各材质的 `shader->version`，真正的默认材质另行创建。

相对本地修复前 checkpoint `5f0e621`，本次原生 C++ 只改四个文件：

| 文件（相对 `native/overlay/`） | 改动 |
| --- | --- |
| `drivers/gles3/rasterizer_scene_gles3.cpp` | 仅 NX 跳过上述构造期绑定，保留初始化、RID 创建/释放、实际材质按需编译、默认材质和非 NX 分支。输出 `gles.scene.default_shader.bind.skipped_unused`。 |
| `platform/nx/godot_nx.cpp` | 增加启动身份标记 `NATIVE_STARTUP_FIX_1`。 |
| `platform/nx/nx_motion.h`、`.cpp` | 增加只读 `NXMotion.get_render_status()`，返回已有 shader 计数/计时，供脚本记录预热前后差值。没有改变体感算法或音频队列。 |

`native/cloud-build/native-start1-review.patch` 仅供审阅；**完整 overlay 已包含改动，不要再次应用该 patch**。20 个 overlay 文件中其余内容是既有适配，必须一起保留。不要叠加旧 `native-phase1-overlay`、IO/EGL 第二阶段提案或实验 Mesa 缓存。

跳过一次无绘制引用的绑定不代表所有游戏/驱动组合都已验证，也不能保证约 20 秒全部消失。需在新的实际运行日志中区分真正减少的耗时与移至首次使用的初始化成本。云端编译成功不能标记 Switch 性能通过。

## 本地游戏层状态

原预热把方块放在不可见 Track 下，等待 `process_frame` 也不能证明发生了实际绘制。新的脚本先显示准备界面，在当前场景、相机内绘制共享真实材质的临时对象并触发粒子，等待 `frame_post_draw`，再加载谱面/音频并开始播放；同一进程后续进歌复用准备状态。

这使准备工作发生在播放前，目标是避免歌曲已经开始时突然卡住，不承诺首次进歌零等待。`get_render_status()` 只辅助观测；脚本检查接口是否存在，旧引擎缺少该接口也能执行预热。真实帧耗时也已由脚本改为墙钟计时。

本地 PCK 导出及 11 组回归通过，桌面 OpenGL 实际绘制专项 789 项检查通过，`failures=[]`；这些不是 Switch 验证。新引擎尚未编译，游戏层源码/PCK由本地保管，不放入本引擎交接包。

## 固定输入

- 社区 Godot NX commit：`1467fbb330a5085e09f7abdbe308d6dd0e117957`。
- 归档地址：`https://codeload.github.com/Decryptu/godot/tar.gz/1467fbb330a5085e09f7abdbe308d6dd0e117957`。
- 归档 SHA256：`dee5146c00889d9d872e37eaa5f011739b13ab18d7cd6bf9040e44fe49cf1341`。
- 工具链镜像：`devkitpro/devkita64@sha256:82575ea78651b530b2e232bb3799cfd1fe331514e053d5f724bb4b28191fb79d`，`linux/amd64`。
- devkitA64 r29.2-1 / GCC 15.2.0，libnx 4.12.0-1，switch-tools 1.13.1-1，switch-mesa 20.1.0-5，switch-libdrm_nouveau 1.0.1-2，SCons 4.10.1。
- 完整当前 overlay 身份在 `native/OVERLAY-SHA256.json`；整个交接包输入校验在根目录 `INPUT-SHA256.txt`。
- `native/evidence/` 中的构建 manifest/模块头是 **0.3.4-audio1 历史参考**，不能作为本次构建结果返回。

必须使用 `native/build_native.sh` 的模块配置，尤其保留 Noise、CSG、FreeType、TextServerAdvanced、GDScript 及既有音频/物理模块。RenderingDevice 关闭，OpenGL Compatibility 开启。不要为通过编译随意裁模块或升级 Godot/Mesa/libnx。

## 构建

在解压后的包根目录执行。需要 Python 3.12+；恢复脚本拒绝覆盖已有 `native/engine`。

```sh
sha256sum -c INPUT-SHA256.txt
python3 native/restore_engine.py
python3 native/cloud-build/verify.py --source-only
```

若云端已有经过核对的上述固定工具链，可设置其实际目录，直接运行：

```sh
export DEVKITPRO=/实际工具链目录/opt/devkitpro
export DEVKITA64="$DEVKITPRO/devkitA64"
export PATH="$DEVKITPRO/tools/bin:$DEVKITA64/bin:$PATH"
python3 -m SCons --version
bash native/cloud-build/build.sh
```

若使用 Docker，在云端运行以下命令；无须在用户 Mac 安装 Docker：

```sh
docker build --platform linux/amd64 -f native/Dockerfile -t open-saber-engine:start1 .
docker run --rm --platform linux/amd64 -v "$PWD:/src" -w /src \
  open-saber-engine:start1 bash native/cloud-build/build.sh
```

Dockerfile 仅补宿主辅助包及固定 SCons，不升级固定 devkitPro。若无 Docker，允许使用先前已验证的等价 Linux 工具链；构建脚本会核对关键静态库哈希并记录编译器/SCons。不要仅凭工具链目录名称认定版本一致。

构建入口拒绝覆盖已有输出目录/返回 ZIP。失败后保留日志，说明具体失败原因；不要将旧 ELF 改名交付，也不要扩大到其他启动优化。确需超出这四个 C++ 文件的修正时，交回明确 diff 和原因，由本地审阅后再整合。

## 必须返回的文件

成功时自动生成 `build/OpenSaber-engine-start1-return.zip`，包含目录 `engine-start1/`：

1. `native-program.nro`：由本次 ELF 经官方 `elf2nro` 生成，**不带 PCK、NACP、图标或 ASET 尾部**。
2. `godot.nx.template_release.arm64.elf`：实际本次构建的未 strip ELF，供本地审计及后续符号排查。
3. `modules_enabled.gen.h`、`register_module_types.gen.cpp`：本次生成的模块证据。
4. `readelf.txt`、`build.log`、`build-exit.json`、`toolchain.txt`、`toolchain-check.json`、`scons-env.json`。最后一项从本次 SCons 实际生成的环境中只导出构建选项，不含宿主环境变量。
5. `SOURCE-OVERLAY-SHA256.json`、`MANIFEST.json`、`SHA256SUMS.txt` 和 Godot 许可证/版权文件。

脚本检查 AArch64 ELF、必需模块、NRO 纯程序长度、新启动标记及渲染统计 API 字符串，并记录全部返回文件哈希。此检查证明构建身份/结构，不证明 Switch 运行或通用渲染兼容性；manifest 必须保持 `hardware_verified=false` 和 `performance_verified=false`。

编译器生成的 `.map` 留在云端构建目录，若需进一步符号排查可另行返回；不把整套工具链、对象文件或原工作区打包。返回 ZIP 中不应包含设备日志、账号信息、密钥或第三方音乐。

## 本地收到后如何接续

本地核对返回包哈希、源码身份和模块，再用当前游戏候选 PCK 封装。以下命令由本地执行，云端不用准备这些游戏文件：

```sh
python3 tools/build.py assemble \
  --program-nro build/engine-start1-return/engine-start1/native-program.nro \
  --pck build/game-0.3.10-start1-a3.pck \
  --output build/OpenSaber-0.3.10-start1.nro --version 0.3.10-start1
python3 tools/build.py inspect build/OpenSaber-0.3.10-start1.nro
```

本地同时检查实际 PCK 对原生模块的要求、完整原始中文 OTF 和显示名/图标。必须用 `assemble` 接入新程序，不能误用 `repack` 再取旧引擎。设备更新后以新启动标记和同会话日志评价黑屏、预热/谱面/音频阶段；不把桌面或云端测试当作真机结论。

## 可直接发给云端的任务说明

> 请解压此包，先读 `native/cloud-build/HANDOFF.zh-CN.md`。按已固定的 Godot NX 源码和完整 overlay 构建 `engine-start1`，复用原有匹配工具链即可。修复代码已包含，不要重做排查或重复打补丁；不处理游戏 PCK、NSP 和设备配置。执行包内构建/校验流程，返回 `OpenSaber-engine-start1-return.zip`，明确编译结果、失败项和未进行 Switch 实机验证。若构建失败，保留并返回具体日志，不以旧程序替代。
