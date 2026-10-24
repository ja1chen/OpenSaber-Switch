# macOS 本地开发

当前游戏基线是 `0.3.8-controls`，复用的原生引擎基线是 `0.3.4-audio1`。
项目源码与构建工具的说明见 `HANDOFF.zh-CN.md`。

## 环境

- Python：本机 Homebrew Python 3.14.8，无额外 Python 包。
- 编辑器：官方 Godot 4.8-dev7，独立放在 `.local-tools/godot-4.8-dev7/Godot.app`。
- 编辑器下载来源：https://github.com/godotengine/godot-builds/releases/tag/4.8-dev7
- `.local-tools/godot-4.8-dev7/SHA512-SUMS.txt` 保存官方校验值。
- 系统已有的 Godot 4.6.3 不适用于本项目固定构建入口。

在项目根目录执行：

```sh
source tools/local-env.sh
"$GODOT" --version
python3 tools/verify_source.py
```

## 游戏资源构建循环

只修改 `game/adapter` 和 `game/tools` 等 canonical 源码。`build/project` 是生成结果。
每次选取新的工程、PCK 与 NRO 输出路径，入口拒绝覆盖已有结果。

```sh
python3 tools/build.py compose --output build/project-next
python3 tools/build.py export --godot "$GODOT" \
  --project build/project-next --output build/game-next.pck
python3 tools/build.py test --godot "$GODOT" --pck build/game-next.pck
python3 tools/build.py repack \
  --base-nro "/绝对路径/Open-Saber-Switch-0.3.8-controls.nro" \
  --pck build/game-next.pck --output build/Open-Saber-next.nro \
  --version 0.3.8-next
python3 tools/build.py inspect build/Open-Saber-next.nro
```

`export` 会补入并校验完整的原始中文 OTF。`test` 使用隔离的临时 HOME，解析六组测试结果；日志位于 `build/test-logs`，下一次运行会更新同名日志。

## 验证范围

本地资源导出和桌面脚本测试不能证明 Switch 的 GPU、音频连续性、六轴或性能。
复用程序段的 NRO 不包含本次原生编译。Docker/devkitPro 尚未安装；需要修改原生引擎时，按交接中的固定工具链路线单独准备。

初次验证的环境与源码对比证据位于 `build/local-environment.json`。
当前目录来自源码交接包，初次检查时没有 `.git`；未初始化或提交 Git。

首次 Git 快照排除本地工具、生成产物、上游 `debug.keystore` 和 `nsp-builder4/builder/vendor/rsa_keys.h`。后两项仍保留在本地交接目录；因此仅克隆 Git 仓库不会包含完整交接清单，`verify_source.py` 会报告对应缺项。当前游戏资源构建不依赖这两项；独立 NSP Builder 源码不应视为已完成克隆后的构建验证。

## 2026-10-24 本地验证结果

- 950 个交接源码文件校验通过；生成工程的 102 个游戏脚本与原发布 PCK 逐字节相同。
- 固定编辑器已通过官方 SHA512 校验，实际版本为 `4.8.dev7.official.c971f93e7`。
- `build/game.pck` 导出成功，309 个条目，包含完整 16,437,296 字节原始中文 OTF。
- 六组测试的 RESULT 均已解析：输入 22、中文/UI 45、加速度 15、原场景集成 111、粒子 9 项，共 202 项检查；另验证 7 个依赖脚本加载，无失败。
- `build/Open-Saber-local.nro` 重封装及 inspect 通过，版本 `0.3.8-local`。程序段 SHA256 仍为 `f73ed63b78cab30003117f082759b08b61707e0a50b32d1ed6cbfea7cb9f5132`。
- 构建/测试日志分别在 `build/local-export.log`、`build/local-test.log` 和 `build/test-logs/`；封装报告在 `build/Open-Saber-local.build.json`。

首次导入时曾记录尚未生成导入缓存的资源加载错误；导入完成后实际 PCK 的全部回归通过。仍记录 macOS 系统 CA 证书读取 `ret != noErr` 错误，以及旧 Roboto theme UID 回退到资源路径的警告。测试没有验证在线 HTTPS 功能；这些日志不能视为已解决。没有 Switch 真机验证，也没有原生引擎重编。
