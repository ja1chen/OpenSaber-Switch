# Switch 启动方式与数据目录

本文档补充 [README](../README.zh-CN.md) 中关于 Switch 入口模式、HOME 快捷方式与用户数据目录的详细说明。以下操作以设备已经具备可用的 Atmosphère、hbmenu 和相应启动环境为前提；本项目构建命令只生成 NRO，不创建 HOME 图标。

## 完整应用模式（游戏模式）

游玩请使用完整应用模式（应用接管）或已验证可用的 HOME 转发器：

1. 将 `build/final/OpenSaber.nro` 放到 SD 卡的 `/switch/OpenSaber/OpenSaber.nro`（Switch 路径为 `sdmc:/switch/OpenSaber/OpenSaber.nro`）。
2. 回到 HOME，选中一个已安装、可以正常启动的游戏。
3. **按住 R，再按 A 启动游戏**；如出现用户选择，继续按住 R，直到进入 hbmenu 后再松开。
4. 确认 hbmenu 没有显示 `Applet Mode`，进入 OpenSaber 目录，选择 OpenSaber 启动。

这是应用接管（借用已安装游戏入口启动 hbmenu），不是按住 R 打开相册。若设备修改过启动按键，以其 `atmosphere/config/override_config.ini` 为准；默认覆盖配置见 [Atmosphère 配置模板](https://github.com/Atmosphere-NX/Atmosphere/blob/master/config_templates/override_config.ini)。

## 相册入口（Applet Mode）

在 Atmosphère 默认配置下，从 HOME 打开相册会进入 hbmenu，再选择 OpenSaber。但这个入口属于 **Applet Mode（小程序模式）**，资源额度与完整应用模式不同，不能把它当作上述游戏模式。

本项目不以相册模式作为完整游戏的运行验证标准。若相册显示照片，请检查设备已有的覆盖配置，不要假定所有设备使用相同按键。

## 创建 HOME 桌面快捷方式（转发器）

快捷方式是指向 SD 卡 NRO 的**转发器**（forwarder），不是把游戏完整打包进图标。可使用外部转发器工具；例如在自行准备好 [NTON 所需环境](https://github.com/rlaphoenix/nton#readme) 后，从工程根目录执行：

```sh
nton build build/final/OpenSaber.nro --sdmc "/switch/OpenSaber/OpenSaber.nro"
```

按工具说明将生成的转发器 NSP 安装到支持它的设备环境，之后在 HOME 选择 OpenSaber 图标启动。此步骤独立于项目构建与 FTP 上传，上传 NRO 本身不会生成图标；仓库不提供转发器安装器，也不自动准备其依赖或修改设备配置。

快捷方式创建后，NRO 必须继续保留在上述路径：

- 后续更新退出游戏后替换同一路径的 NRO 即可；更改路径则需要重新创建指向新路径的快捷方式。
- 转发器与系统版本的兼容性须按所用工具说明确认；无法启动时，先用完整应用模式检查 NRO 本身。

## 用户数据目录

Switch 的 `user://` 固定映射到 SD 卡根目录 `sdmc:/OpenSaber/`：

| 路径 | 用途 |
| --- | --- |
| `sdmc:/OpenSaber/` | 设置、成绩、游玩记录和手柄配置。 |
| `sdmc:/OpenSaber/Songs/` | 导入的歌曲目录；删除歌曲目录前请先退出游戏。 |
| `sdmc:/OpenSaber/Diagnostics/` | 诊断日志；原生早期启动日志为 `launch.log`。 |
| `sdmc:/OpenSaber/cache/` | 缓存及引擎自身的缓存子目录。 |
| `sdmc:/OpenSaber/temp/` | 下载临时文件。 |
| `sdmc:/OpenSaber/LanImport/` | 局域网导入目录。 |

桌面版使用系统用户数据目录中的 `OpenSaber`，不使用 SD 卡路径。
