# 构建架构与依赖 / Build architecture and dependencies

## 中文

### 组件关系

```text
Mesa Switch 上游 + 本项目补丁 → Mesa SDK ──┐
Godot NX 上游 + 本项目 overlay ───────────┴→ 引擎程序 ─┐
OpenSaber 上游 + 本项目游戏代码和资源 → 游戏 PCK ─────┴→ Switch 游戏 NRO
```

Godot NX 是在固定 Godot 上游基础上增加 Switch 平台支持的引擎分支。Mesa Switch 是独立的图形库和驱动实现；本项目的 Godot NX 通过 Mesa 提供的 EGL、OpenGL ES 和 NVC0 驱动访问图形硬件。本项目完整构建先编译 Mesa，再将生成的 Mesa SDK 静态链接到 Godot NX 引擎程序。Mesa 不是 Godot NX 的源码目录，也不是运行时需要另行安装到 Switch 的组件。

### 源码、环境与产物

| 位置 | 内容与用途 |
| --- | --- |
| `third_party/opensaber/` | 固定提交的 OpenSaber 上游游戏源码；游戏组合流程选取其中的文件，再应用本项目修改。 |
| `third_party/godot-nx/` | 固定提交的 Godot NX 引擎源码；完整原生重建时导出为工作副本，再叠加 `native/overlay/`。 |
| `third_party/mesa-switch/` | 固定提交的 Mesa Switch 源码；完整原生重建时导出为工作副本，再应用 `native/mesa26/` 中声明的补丁。 |
| `native/` | 本项目的原生 overlay、来源锁、编译配方、补丁和校验工具，不是上游完整源码。 |
| `build/intermediate/current/native/` | 当前原生工作区和编译结果，包括 Mesa SDK 和 `mesa-return/native-program.nro` 独立引擎程序。 |
| `build/intermediate/current/` | 当前生成的游戏工程、PCK、测试日志及其他中间文件。 |
| `build/final/OpenSaber.nro` | 最新最终游戏包，包含原生程序和游戏资源。 |

`third_party/` 的三个来源均为 Git 子模块；父仓库的 gitlink 记录固定提交，原生来源和补丁约束另见 `native/source-locks/`。构建流程检查所需来源并生成工作副本，不直接修改上游子模块。游戏组合仍会使用 OpenSaber 上游源码；只有在需要原生重建时才重新导出和编译 Godot NX 与 Mesa。

### Apple Container 的作用

本项目在 macOS 上使用 Apple Container 运行隔离的 Linux/amd64 构建环境。`native/mesa26/Containerfile` 从固定的 devkitPro 镜像准备交叉编译器及其他依赖，生成 `opensaber-native:current` 镜像。镜像是工具环境，不是这三个上游源码的替代品。完整构建时，脚本将项目根目录挂载到容器的 `/src`；容器使用项目源码、配方和工作区编译，产物写回项目的中间目录。游戏 PCK 的导出和桌面测试使用主机上固定版本的 Godot 编辑器。

在本项目使用的 Apple Container 安装中，其镜像、快照及其他运行数据位于用户目录的 `~/Library/Application Support/com.apple.container/`，不属于项目的 `build/` 目录。该目录由 Apple Container 管理，可能包含多个镜像和其他容器数据。依赖镜像可在以后重用；构建脚本创建的临时构建容器退出后会移除。脚本仅在自行启动服务时负责停止服务，不会停止原本已运行的服务。

### 何时复用与清理

只修改游戏脚本或资源、且确认现有原生程序仍满足需求时，可直接复用中间目录的独立程序，重新生成 PCK 并组装 NRO，不需要重新编译 Mesa 或 Godot NX。Godot NX、Mesa、原生 overlay 或构建选项改变，或者新资源需要现有引擎缺少的模块时，需要完整原生重建；不能确认兼容性时也应重建。程序散列和已有审计只能证明已检查的身份与属性，不能证明所有新资源或真机行为都兼容。

游戏构建的 `--clean-game` 只清理既有游戏生成工程、PCK、候选 NRO 和测试日志，保留原生工作区。完整原生重建的 `--clean` 会删除整个 `build/intermediate/current/`，包括耗时编译的原生工作区；先处理需要保留的内容，再有意执行。两者均不清理容器镜像或 `build/final/`。具体命令和前置条件见[中文 README](../README.zh-CN.md#构建与测试)，Mesa 配方细节见 [Mesa 说明](../native/mesa26/README.zh-CN.md)。

## English

### Components

OpenSaber supplies the upstream game source and resources. Godot NX is a Godot engine branch with Switch platform support. Mesa Switch is a separate graphics library and driver implementation: in this build Godot NX uses its EGL, OpenGL ES and NVC0 components. The full native pipeline builds Mesa first, then statically links the resulting SDK into the Godot NX program; Mesa is not installed separately on the Switch.

### Sources, environment and outputs

- `third_party/opensaber/`, `third_party/godot-nx/` and `third_party/mesa-switch/` are pinned Git submodules. Game composition selects OpenSaber files; a full native build exports clean Godot NX and Mesa working copies and applies the project's overlay and patch without modifying the submodules.
- `native/` contains project-owned source locks, overlays, recipes, patches and checks. `build/intermediate/current/native/` holds native workspaces and outputs, including the standalone `mesa-return/native-program.nro`. The current game project and PCK also live under `build/intermediate/current/`.
- `build/final/OpenSaber.nro` is the latest assembled game package, containing the native program and game resources.

Apple Container provides the isolated Linux/amd64 devkitPro build environment. The image built from `native/mesa26/Containerfile` supplies tools, not replacement upstream source: the full build mounts the project root as `/src` and writes generated files back to the project workspace. The pinned host Godot editor exports the game PCK and runs host tests. In the Apple Container installation used here, images, snapshots and other runtime data are managed under `~/Library/Application Support/com.apple.container/`, outside the project. This directory can contain data for multiple images and containers.

For script or resource changes, reuse the standalone intermediate program only when it remains compatible; rebuild the PCK and assemble a new NRO without compiling Mesa or Godot NX. Native source or build-option changes, missing required modules, or uncertain compatibility require a full native rebuild. Hash and audit checks do not establish compatibility with every new resource or prove Switch behavior.

`--clean-game` removes prior generated game outputs and test logs while preserving the native workspace. A full rebuild's `--clean` removes the entire current intermediate directory, including the expensive native outputs; handle anything needed before using it. Neither option deletes container images or `build/final/`. See the [English README](../README.md#build-and-test) for commands and prerequisites and the [Mesa notes](../native/mesa26/README.zh-CN.md) for recipe details.
