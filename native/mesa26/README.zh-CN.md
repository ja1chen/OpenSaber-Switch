# Mesa 26 原生 GLES 缓存接入（方案 B）

独立于 Mesa 20.1 缓存补丁方案，从 main 的 Godot/游戏源码接入。
固定 `danfromtico/mesa-switch` 的 Mesa 26.2.4 提交
`0ff52079ca9e9e837ed27eb95a8d239f439a1864`，来源/压缩包/补丁哈希在 SOURCES.json。
Godot 仍使用 GLES Compatibility，Mesa 只构建原生 NVC0；不启用 Zink/NVK。
Mesa 静态链接到应用，不修改 Switch 系统配置。

## 实现

- 使用该社区分支已有 Horizon 文件缓存后端、NVC0 编译输入/输出序列化。
  Transform Feedback 映射由已恢复的编译输出重新生成；不移植旧方案的序列化补丁。
- 项目补丁仅增加 NVC0 总调用、机器码命中、实际代码生成时间及 SO 分项计数。
- `identity.py` 将固定源码、补丁、构建配方、编译器及关键 SDK 库哈希绑定为构建身份。
  `MESA_GIT_SHA1_OVERRIDE` 把该身份写入 Mesa 自身的缓存键；完整身份同时进入 Godot 缓存键。
- 默认 NVC0，驱动缓存位于 `sdmc:/switch/OpenSaber/Cache/mesa26`，设置容量参数 128M。
  兼容审查发现：Switch EGL 默认启用 FOZ 单文件缓存，该写入分支不执行 max_size 淘汰；
  因此 128M 不是此后端的硬上限，长期增长和旧身份目录清理仍需处理。
  新身份首次仍须建立缓存。Godot 缓存使用其原有 user:// 缓存路径并通过身份隔离。
- NX 按实际绘制需要编译并保存 shader specialization，避免为了缓存提前编译未用变体。
- Godot 缓存读取前验证 GLSC 格式、总大小、条数和每段范围；驱动拒绝二进制时清理已创建
  的 GL program 并回退编译。检查不能替代真机 GPU 验收。
- SDK 头文件/静态库放在独立 prefix；SCons 校验 SDK 文件哈希，用绝对库路径和 GNU rescan
  group 链接，不链接旧 `drm_nouveau`。空 `nx_mesa26_prefix` 保留旧构建入口。

## 可复现构建

使用现有 Apple Container 的 Linux/amd64 devkitPro 环境。Containerfile 只在 Linux guest
安装固定版本的构建辅助工具，不升级固定 Switch SDK；不安装 macOS 工具或登录启动项。
容器启动/停止由外层执行者管理，脚本不会注册服务或连接设备。结束后应停止并注销运行服务。

1. 在本地用 `native/restore_engine.py --archive <已校验的Godot源码包> --output <新目录>`
   恢复固定 Godot 和当前 overlay，不复用另一候选的源码/目标文件。
2. `python3 native/mesa26/prepare_source.py --archive <Mesa源码包> --output <新源码目录>`。
3. Linux guest 设置 `MESA26_SOURCE`、全新的 `MESA26_BUILD`、`MESA26_STAGE`，执行
   `bash native/mesa26/build_mesa.sh`。
4. `python3 native/mesa26/prepare_sdk.py --build "$MESA26_BUILD" --stage "$MESA26_STAGE" --output <新SDK目录>`。
5. 设置 `NX_ENGINE_DIR`、`NX_MESA26_PREFIX`、全新的 `NX_MESA26_OUT`，执行
   `bash native/mesa26/build_engine.sh`。保留实际构建日志、模块注册文件、ELF/NRO 和 link map。
6. 使用 `tools/build.py compose/export/test/assemble` 生成最终游戏包；不要把纯引擎 NRO 当完整游戏。
   必须核对实际 PCK、完整 CJK 字体、真实 SCons 配置与实际模块注册。

### 运行证据

NXMotion 的 get_render_status() 返回：
`binary_loads`、`binary_failures`、`mesa_nvc0_translates`、`mesa_nvc0_cache_hits`、
`mesa_nvc0_compile_us`、`mesa_nvc0_so_calls`、`mesa_nvc0_so_cache_hits`、`mesa_nvc0_so_compile_us`。
这些值均为本进程累计值，菜单预热记录差值；启动/退出日志也保存计数。
“compile_us”仅计实际 nv50_ir_generate_code，不把读取/恢复缓存时间混入。

编译、桌面回归和文件结构通过，不代表 Switch 的冷/暖缓存性能、粒子、透明材质、
场景切换或连续运行已通过。必须把真机结果单独记录。

## 本次本地候选

2026-10-27：`engine-mesa26` / `0.3.24-mesa26` 已完成本地交叉编译、程序段/链接图校验及
运行包组装。运行包位于 `build/OpenSaber-0.3.24-mesa26-switch.zip`，纯引擎与 ELF 在
`build/mesa26/native-return/`；聚合证据在 `evidence/MESA26-VALIDATION.json`。
原生 29 模块匹配基线，112 脚本/完整 CJK/157 类严格模块审计通过，22 组桌面 RESULT/failures
通过。程序缓存边界检查 Mac/Linux 各52项。实际编译的 Mesa 源码12911文件与声明来源一致。
Apple Container 运行服务已停止并注销，无登录启动项；已通过 FTP 替换设备 NRO，临时及最终文件完整回读 SHA 一致，未备份旧包；源码与验证记录随本次提交保存。
Switch 的渲染正确性、长期稳定性、冷/暖缓存命中与耗时尚未验收。
