# 构建、校验与部署说明

本文档补充 [README](../README.zh-CN.md) 与[构建架构与依赖](BUILD-ARCHITECTURE.md)之外的详细构建、依赖锁定、发布校验与部署流程。

## 源码装配与依赖锁定

源码筛选与有序补丁契约位于 `extensions/integrations/opensaber/profiles/switch/`。装配流程从固定 Git 对象导出选定文件，检查散列及子模块状态，全部通过后才发布生成树。

详细依赖锁定如下：

- **Git 与 Python 3.10+**：用于独立构建和依赖检查；不要使用 Python `-O`。
- **Open Saber 上游**：`https://github.com/leandrodreamer/BeepSaber.git`，由父仓库子模块提交记录固定到 `64200ad3572b634ae57159e234e87b5e3e5d96eb`。来源清单只允许已审查的文件进入生成工程，不会自动打包完整上游。
- **官方 Godot 4.8-dev7**（`4.8.dev7.official.c971f93e7`）：用于无界面导入、PCK 导出和桌面测试。可通过环境变量 `GODOT` 或命令行参数 `--godot` 指定；macOS 可执行 `source tools/local-env.sh`，使用 `.local-tools/` 下的独立安装。
- **完整 Noto Sans CJK SC Regular OTF**：位于 `apps/switch/assets/fonts/NotoSansCJKsc-Regular.otf`。导出会验证 PCK 中的原始字体，编辑器能显示字体不等于最终 PCK 已包含它。来源和许可位于同目录。
- **原生重建专用依赖**：固定的 `Decryptu/godot` 源码提交 `1467fbb330a5085e09f7abdbe308d6dd0e117957`、经过校验的 `native/overlay/` 和 devkitPro 工具链。子模块提交记录和 `native/source-locks/godot-nx.json` 共同锁定源码及 overlay 身份。`native/Dockerfile` 通过镜像摘要固定 `devkitpro/devkita64`；`native/restore_engine.py` 需要 Python 3.12 或更高版本。Noise、CSG、FreeType、TextServerAdvanced 等所需模块见 `native/module-baseline.txt`。

## 仅重建游戏脚本和资源

当 `build/intermediate/current/native/mesa-return/native-program.nro` 中的原生程序仍兼容时，可以直接复用它，无需编译 Mesa 或 Godot NX：

```sh
source tools/local-env.sh
python3 tools/build_game.py dev --check
python3 tools/build_game.py dev --clean-game
```

- `--check` 只检查前置条件，不会删除文件或启动构建。
- `--clean-game` 只清除当前目录中已有的游戏生成工程、PCK、候选 NRO 和测试日志，保留原生工作区、独立程序和 `build/final/`。这些游戏产物不存在时可省略参数；否则脚本会停止并提示。
- 脚本检查独立程序与原生审计报告的散列、overlay 和 Mesa 来源及部分配方，然后重新组合游戏源码、导出 PCK、执行全部桌面测试并检查结构化 `RESULT`，使用该独立程序组装和校验新 NRO，成功后才替换最终文件。失败时原最终 NRO 保留。流程不连接设备、不提交 Git，也不要求容器。`dev` 是少于 16 个 UTF-8 字节的显示字符串，不表示已发布版本。
- 如果独立程序或其原生审计材料已被删除，此入口会停止，须完整重建；不会从最终 NRO 反向提取程序。

### 兼容性确认与低层入口

**兼容性须自行确认**：程序段散列只能证明复用的是哪个程序，不能证明它对应当前原生源码或支持新资源。Godot NX、Mesa、`native/` 覆盖文件或原生构建选项有变化，或者新资源需要现有引擎没有的模块时，必须完整重建原生程序。无法确认兼容性时也应完整重建；必要时使用 `tools/audit_pck_modules.py` 和匹配该引擎的模块资料检查资源依赖。桌面测试不能替代 Switch 实机验证。

低层入口仍可单独使用：

- `tools/build.py` 的 `compose`、`export`、`test`、`assemble` 和 `inspect`，以及 `tools/promote_nro.py`。`assemble` 需要不含 ASET 尾部的纯程序 NRO。测试检查每组结构化结果的检查数和 `failures`，日志仅保存在 Git 忽略的位置。
- 使用 `--release` 会启用发布检查：父仓库已提交的 `HEAD` 必须记录来源清单指定的上游子模块提交，相关发布输入必须没有未提交修改。不使用 `--release` 时允许未提交的开发输入。验证后通过 `tools/promote_nro.py` 将当前 NRO 移至 `build/final/`，仅保留最新版 NRO，不生成 ZIP 发布包或 `.build.json`。
- 原生重建也可直接使用 `native/restore_engine.py`、`native/build_native.sh` 和 `native/Dockerfile`，并检查实际资源与模块基线。编译前 `native/verify_engine.py` 校验固定上游完整源码树和 overlay；含编译生成文件的工作区须先恢复干净。`tools/audit_pck_modules.py` 可检查 PCK 资源对原生模块的依赖，报告只放在 `local/` 或当前中间目录。启动诊断必须使用独立候选；CPU 计时不等于 GPU 完成、屏幕扫描或听觉输出时间。

## 从当前源码完整重建

macOS 需要已安装的 Apple Container CLI、主机 Python 3.12+ 和固定的 Godot 编辑器。先初始化全部子模块，再从仓库根目录执行：

```sh
source tools/local-env.sh
bash tools/rebuild_switch.sh dev
```

- 上述命令只在 `build/intermediate/current/` 不存在时开始新一轮；目录已存在时会停止，不会自动清理。只有确定要开始完整重建、并已处理需要保留的内容时，才使用 `bash tools/rebuild_switch.sh dev --clean`。
- `--clean` 在前置检查之后、构建开始之前删除整个 `build/intermediate/current/`，包括已编译的 Mesa、引擎、PCK、日志以及放在其中的 NRO；不删除容器依赖镜像或 Switch 上的文件。之后会从源码重新编译 Mesa 和引擎，可能耗时很长，即使依赖镜像已缓存也是如此。流程不复用旧游戏 NRO 或预编译的原生程序。

### 容器环境与流水线阶段

- 入口使用 `native/mesa26/Containerfile`，基于固定的 Linux/amd64 devkitPro 镜像生成 `opensaber-native:current`。首次准备环境需要网络，在 Linux 镜像内安装固定的 Python 构建依赖，不在 macOS 安装软件。后续可复用依赖镜像缓存，但每一轮都从当前源码工作区编译 Mesa 和引擎。若脚本启动了 Apple Container 服务，会在退出时停止；原本已运行的服务保持运行。依赖镜像保留供下次构建使用。
- 执行顺序为：检查来源选择、准备容器、导出固定 Godot NX 与 Mesa 子模块、应用并校验 overlay 和 Mesa 补丁、校验工具链、编译 Mesa、准备 SDK、编译并审计引擎、组装/导出/测试游戏 PCK、组装并检查 NRO。任一步骤失败都会停止流程。原生源码与中间文件位于 `build/intermediate/current/native/`，各阶段日志位于 `build/intermediate/current/logs/`。
- 检查通过后最终产物移至 `build/final/OpenSaber.nro`，原生审计结果位于同一当前目录的 `native/mesa-return/NATIVE-CHECK.json`。流程检查 ELF/NRO 一致性、链接库、原生模块、完整字体及桌面测试的结构化结果；这些检查不代表 Switch 启动或游玩验证。部署是检查完成后另行明确要求的步骤；重建脚本不会连接设备，也不会创建 Git 提交。
- 仍可单独使用各阶段入口排查问题：`native/restore_engine.py`、`native/mesa26/prepare_source.py`、`build_mesa.sh`、`prepare_sdk.py` 和 `build_engine.sh`。这些是流水线中的阶段，不能代替容器环境准备。原生工作区出现编译生成文件后，再次重建应开始新一轮。

### Godot NX 与 Mesa 26 说明

Godot NX 是基于固定 Godot 提交增加 Switch 平台支持的引擎分支；Mesa 是提供 OpenGL ES/EGL 等图形 API 和驱动实现的独立组件，Godot NX 通过它访问 Switch 图形硬件。`native/mesa26/` 是项目的 Mesa 26 构建配方和补丁，外部来源锁定在 `native/source-locks/mesa-switch.json`；只有按该方案重建时才需要这些源码和工具。普通 devkitPro 原生构建可以不指定 Mesa 26 prefix。现有 NRO 已包含其原生程序，不依赖本地源码目录来运行。

## 部署到 Switch

明确要求部署到 Switch 后，先退出游戏并开启设备的 FTP 文件服务：

1. 用临时文件名上传已验证的 NRO。
2. 完整读回并核对大小与 SHA-256。
3. 替换约定的应用 NRO 路径并再次读回校验；最终校验成功前保留原文件。

之后仍须在 Switch 上检查启动与游玩，FTP 读回只证明文件传输正确。设备地址和传输日志仅保存在 Git 忽略的本地目录。
