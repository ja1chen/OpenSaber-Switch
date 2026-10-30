# Mesa 26 原生 GLES 方案

本目录保存项目自己的 Mesa 26 构建配方、Switch 交叉编译配置、缓存计数补丁和校验工具；这里不是完整 Mesa 上游源码。外部来源、固定提交与项目补丁散列见 [native/source-locks/mesa-switch.json](../../native/source-locks/mesa-switch.json)。原始 Mesa 源码位于只读子模块 `third_party/mesa-switch/`，构建时导出到当前中间目录并校验，不在子模块中应用项目补丁。

Godot NX 使用 GLES Compatibility；Mesa 在 Switch 上提供 EGL、OpenGL ES 和 NVC0 图形驱动实现。此方案将 Mesa 静态链接到应用，不安装系统组件，不修改设备配置。当前保留的 NRO 程序段包含 Mesa 26 构建及诊断标记；标记不证明缓存命中、运行性能或真机兼容性。

## 构建边界

- `native/restore_engine.py` 按固定 Godot NX 上游和项目 overlay 创建引擎工作区；`native/verify_engine.py` 在编译前检查完整上游树与 overlay。构建后若工作区含生成文件，下一轮应先恢复干净工作区。
- `prepare_source.py` 校验固定的干净 Mesa 子模块并在工作副本中应用声明的项目补丁；`build_mesa.sh` 使用 Linux/devkitPro 环境和 Switch 交叉配置，`prepare_sdk.py` 准备独立 SDK。
- `build_engine.sh` 使用 `NX_ENGINE_DIR`、`NX_MESA26_PREFIX` 和 `NX_MESA26_OUT`，三者默认位于 `build/intermediate/current/native/`，自定义路径也必须在当前中间目录内。它检查引擎与工具链，再构建原生程序并核验。空的 `nx_mesa26_prefix` 走普通 devkitPro 图形库入口，不使用本 Mesa 26 配方。
- `identity.py` 将固定来源、补丁、构建脚本和 SDK ABI 纳入构建身份；脚本变更会改变后续构建身份，不能把旧缓存或旧身份当作新构建结果。

Mesa 文件缓存使用设备上的本地缓存目录。128 MB 设置不是所有后端的硬容量上限；缓存增长和清理需要单独考虑。桌面回归与静态检查不证明 Switch 上的冷暖缓存命中、画面正确性、稳定性或性能。

完整重建步骤、工具环境和目录布局见根目录 [README.zh-CN.md](../../README.zh-CN.md#从当前源码完整重建) 与 [README.md](../../README.md#rebuild-everything-from-current-sources)。
