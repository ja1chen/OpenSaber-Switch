# 当前环境与 NSP 封装侧复查

最新进展（2026-10-25）：用户已接受 HOME 转发器，并对三文件、重启生效、全局 loader ACID 检查影响明确回复“允许这项系统兼容修改”。游戏、Sphaira 与三项兼容文件现已通过 FTP 写入并读回 SHA 校验，启动标记最后写入；package3 和原有 hbmenu.nro 未变。整合包为 `build/OpenSaber-HOME-setup-20261025.zip`，具体操作与证据见 [README-HANDOFF.md](README-HANDOFF.md)。下文“仅改 NSP、不改系统”及“尚未授权”的讨论保留为历史背景；当前授权仅覆盖已说明的三项兼容文件。用户随后确认“已经创建，并且启动了”，记录为用户报告的真机 HOME 启动成功。未另行取得重启后的 sys-patch 日志，未扩展为整曲、音频或性能验收。

2026-10-24 用户报告：`20.2.0 AMS 1.9.2 | S`，从 Payloads 启动 fusee。其他能正常启动的是普通游戏包；此前失败的 Open Saber NSP 已删除。用户明确要求保持现有系统不变，仅修改本游戏 NSP，使其独立从 HOME 启动。2026-10-25 用户提供 HTTP Server 后，已授权并完成相关文件的只读核对，结果见文末；系统修改仍未获授权。以下 2026-10-24 的停止条件保留为当时决策记录，不以 HBL/title takeover 替代最终目标。

## 封装侧已确认的事实

| 层级 | 本项目实现 | 能证明什么 |
| --- | --- | --- |
| NSP/PFS0、哈希、内容表 | Builder4 生成及结构回归 | 容器与内容一致性；不证明平台认证 |
| Program NCA 第二签名 | `vendor/nca.c` 使用自制 RSA 签名，`vendor/npdm.c` 写入相应公钥 | 与自制公钥的匹配；不提供上级平台认证 |
| NPDM ACID 签名 | canonical `inputs/exefs/main.npdm` 的 256 字节签名全零 | 平台签名缺失，未获信任链认证 |

当前 NPDM：1136 字节，SHA256 `a3c771d7590079559d0f3b05f8bb957d4c5f5500338bc80c0f3f7b41d82657a0`。本地重跑现有 7 项 launch-contract 回归全部通过；其正确结果仍为 `normal_home_launch_ready=false`。任意非零签名字节也不会被误判为已认证。

重新检查 [npdm.c](builder/vendor/npdm.c) 与 [nca.c](builder/vendor/nca.c)：NPDM 处理只改写用于 NCA 第二签名的公钥，NCA 生成只签对应 NCA 头部，两者没有生成平台认可的 ACID 签名。[switch-tools 的 npdmtool](https://github.com/switchbrew/switch-tools/blob/master/src/npdmtool.c) 同样将 ACID 签名初始化为零；更换为这个生成器也不会补齐认证。

## 与普通游戏包的区别

普通发行游戏通常保留原程序受平台认证的元数据。改动 NSP 外层容器，不必然改动其中 ACID 的签名及签名覆盖的数据；因此“普通游戏 NSP 能启动”与“新自制程序因 ACID 无效被拒绝”可以同时成立。未读取那些游戏包，不能把它们当成同环境已放行无平台签名自制程序的证据。

ACID 中的签名和其中用于 NCA 第二签名的公钥是不同层级，不能用自签 NCA、重新加密头部或通过外层哈希来替代。格式说明：[NPDM/ACID](https://switchbrew.org/wiki/NPDM#Acid)。

## 错误对应的源代码

已重新取得 Atmosphère 1.9.2 固定提交 `af859d9e658fcb35493080e8053014190661d086` 的 `ldr_meta.cpp`，14819 字节，SHA256 `7e0ecc419047a18799f359c96ab0fc1cef0958b2eae9898cf3274f140859081a`，与交接资料相同。[官方检查](https://github.com/Atmosphere-NX/Atmosphere/blob/af859d9e658fcb35493080e8053014190661d086/stratosphere/loader/source/ldr_meta.cpp#L114-L138) 对平台公钥执行 RSA 验证，失败且程序验证开启时返回 `InvalidAcidSignature`。普通安装应用分支调用这项检查，位于游戏进程创建之前。

历史失败记录为 `2009-0011 / InvalidAcidSignature`。因实际失败的 NSP 已删除，本轮无法核对那个成品的哈希与逐字节内容，不声称已经重新验证该成品。当前源码及 canonical 输入本身仍明确缺少平台认证。

## 当前结论

没有找到同时满足“系统策略不变、仅修改公开自制 NSP 封装、独立 HOME 启动”的可验证修复。受平台认可的签名发布链目前不在本工程可用工具链内。不能把本轮检查宣称为已修复，也不再生成猜测性 Builder5 或要求用户反复安装验证。

先前系统兼容组件研究已停止，未安装或执行组件、未更改设备。该路线不符合用户本轮约束；其候选源码和网络失败记录仅留在忽略的 `build/` 目录。未自动提交 Git。

## 公开资料复查与下一步方案（2026-10-24）

本次按用户要求重新联网查证，重点是成熟封装工具是否提供了针对当前失败阶段的例外。下面的结论只覆盖已检查的公开实现，不把“未找到方案”扩大为所有未来实现均不可能。

| 候选 | 本次直接证据 | 对当前错误的作用 |
| --- | --- | --- |
| NTON | [项目 README 的启动失败说明](https://github.com/rlaphoenix/nton#the-forwarder-does-not-launch-the-software-was-closed-because-an-error-occurred) 明确区分无效签名与后续加载崩溃 | 没有提供仅重新打包即可满足认证的方案 |
| switch-nsp-forwarder | [0bcb144 的模板 NPDM](https://github.com/TooTallNate/switch-nsp-forwarder/blob/0bcb14428d59f77ab08f1ac0f9191a8a8521a6f3/romfs/template/exefs/main.npdm) 已下载并本地解析，ACID 签名仍为全零 | 与 Builder4 具有相同的缺失认证条件；其 [0.0.8 更新](https://github.com/TooTallNate/switch-nsp-forwarder/blob/main/CHANGELOG.md) 修复的是 NRO 退出后循环重载，不是进程创建前的认证 |
| Sphaira 1.0.7 | 固定提交 `99b6f08fd5c3effeb99df0130850403bd150fb33` 的 [构建入口](https://github.com/NaGaa95/sphaira/blob/99b6f08fd5c3effeb99df0130850403bd150fb33/hbl/CMakeLists.txt) 使用 npdmtool；[封装源码](https://github.com/NaGaa95/sphaira/blob/99b6f08fd5c3effeb99df0130850403bd150fb33/sphaira/source/owo.cpp#L421-L470) 修改标题、地址空间、CPU 和调试能力 | 这些差异值得在进入执行阶段后核对，但未提供平台 ACID 签名；[npdmtool 源码](https://github.com/switchbrew/switch-tools/blob/master/src/npdmtool.c#L367-L369) 将该签名清零 |

这里的“转发器”是 HOME 图标直接进入游戏、由小型程序读取 SD 上 NRO 的实现方式；它可以符合用户期望的操作体验，并不是因使用 NRO 而被排除。当前排除它作为修复候选的原因，是转发器自身也必须先通过同一进程创建前的检查。

新增本地对照记录在忽略目录 `build/nsp-research-20261024/npdm-comparison.json`。公开转发器模板为 1016 字节，SHA256 `62091d193ac96b2f80956f80ed731e9ce57b8ec1f4d207fa9d9522db43feef68`。这里只解析元数据，没有执行第三方程序、生成可安装 NSP 或进行真机验收。非零签名字节也不自动等于签名有效。Sphaira 的 JSON 配置通过网页读取成功，独立下载遇到 TLS 错误；不把它列为已保存的本地源码。

### 实施顺序与停止条件

1. **封装可行性检查已完成，当前结果是不进入制作新包。** 已对照本项目、公开转发器模板、Sphaira 生成路径和固定 AMS 1.9.2 检查。暂时保留 Builder4 的失败状态；改 SDK、权限、图标、NRO 路径或加密参数没有证据能改变这次 ACID 失败，不据此安排安装测试。
2. **重新启动封装修复需要新的实质证据。** 候选必须说明：在用户现有加载策略下，为什么本程序能通过 ACID 检查，并给出可复核的源码或受信任发布链。普通游戏启动成功、NSP 安装成功、其他固件环境中的演示，以及“换新工具试试”均不满足这个条件。当前没有这样的候选；不安排用户继续收集 SD 配置或重复试包。
3. **若独立 HOME 发布必须实现，可评估正式平台发布路线。** [任天堂公开流程](https://developer.nintendo.com/the-process) 包括开发者及 Switch 权限申请、平台工具、发行协议和审核；[Godot 的主机移植说明](https://docs.godotengine.org/en/4.5/tutorials/platform/consoles.html) 要求相应 SDK 与主机导出实现。它是独立的移植和发布项目，不能承诺现有 libnx NSP 重新签一下就可交付，也不是本次已经启动的流程。
4. **正式路线的下一份交付应先是本地可行性评估。** 具体列出当前 Godot NX/libnx 平台层（图形、音频、文件系统、Joy-Con 六轴、生命周期）到受支持主机导出的替换范围、游戏与歌曲/字体资源的来源清单、引擎版本兼容性，以及需要平台或移植方确认的事项。先依据公开资料和当前代码做差距表，再决定是否投入申请或合作；本次没有注册账号、联系第三方、下载受限 SDK 或付费。

如果以后出现符合第 2 项的封装候选，先在本地完成容器/元数据/能力声明/实际 payload 一致性检查，再提交一个可复核候选进入必要的真机验收。验收目标是 HOME 进入菜单、进入歌曲、暂停/继续、退出后再次启动；本地静态或模拟器成功不能代替该验收。当前尚未到这个阶段。

在现有自制工具链、系统不变的约束内，没有可承诺的 NSP 修复排期。保留 NRO 开发交付不构成 HOME 问题已完成。

## HTTP 只读核对（2026-10-25）

用户提供 Switch HTTP Server，允许读取此前列出的配置、组件和加载器文件。本轮仅执行 GET，没有上传、安装、重启或改变设备配置；未获取设备密钥、账号资料或卡上旧 NSP。原始下载存于忽略的 `build/nsp-device-audit-20261025/private/`，目录权限 0700、原始文件 0600，不纳入源码或交付包。

| 检查项 | 实际结果 | 判断边界 |
| --- | --- | --- |
| `config/sys-patch/` | 目录存在但为空；config.ini 与 log.ini 均 404 | 无可供启用的现有配置或组件运行日志 |
| `atmosphere/contents/420000000000000B/` | 请求 404，父目录列表也无此项 | 标准 sys-patch 组件未安装在此位置 |
| `atmosphere/package3` | 8,388,608 字节，与官方 1.9.2 发布 ZIP 中的文件逐字节一致 | 下载的是原版文件，不是经过该兼容修改的 package3；不等于已读取运行内存 |
| `atmosphere/kips/` | 父目录列表不存在此项 | 未发现此路径下的外部 KIP 替换 |
| `atmosphere/kip_patches/loader_patches/` | 62 个 IPS 文件，没有匹配当前 loader KIP 哈希的文件 | 文件存在不代表已被启动链加载 |

package3 SHA256：`ca06b5069c1fd3db5fdb56fce3773abaa22a8be95fd416b9bb687e7757cf29ab`。所含压缩 Loader KIP SHA256：`1aece790be17ac8216e91c7535c55564eaf3d725b954663a318df37923864e52`。对应 [官方 AMS 1.9.2 发布](https://github.com/Atmosphere-NX/Atmosphere/releases/tag/1.9.2)，发布 ZIP 已完成 CRC 检查。

固定提交的 [fusee 加载源码](https://github.com/Atmosphere-NX/Atmosphere/blob/af859d9e658fcb35493080e8053014190661d086/fusee/program/source/fusee_stratosphere.cpp) 不从 `atmosphere/kip_patches/` 加载通用 IPS；它读取 package3 和可选外部 KIP，并应用内建 nogc。结合用户报告的 fusee 入口，卡上的旧 loader_patches 不能据此视为已放行 ACID。解压后的 loader 也仍保留候选组件所识别的原检查指令；这里只做静态检测，未生成或应用二进制补丁。

这些证据与此前 `InvalidAcidSignature` 拒绝一致。已经可以排除“只需打开当前 sys-patch 配置开关”的判断：标准组件本身也缺失。没有枚举运行中内存，不能把磁盘检查扩大为所有可能运行时修改的完整证明。

### 待授权的最小候选

若用户接受改变加载器策略，可采用固定 [sys-patch v1.5.6](https://github.com/impeeza/sys-patch/releases/tag/v1.5.6) 的组件，只启用 `ldr/noacidsigchk`。源码固定于 `2ca9ba8fc6fa9f02583a5d821ca75a5603937389`；[配置读取及执行逻辑](https://github.com/impeeza/sys-patch/blob/2ca9ba8fc6fa9f02583a5d821ca75a5603937389/sysmod/src/main.cpp) 会给缺失键写入默认值，因此必须显式关闭其他全部补丁，不能只写 ldr 一节。

拟新增以下三项；这是候选范围，不是已经应用的设备改动：

1. `atmosphere/contents/420000000000000B/exefs.nsp`：上游模块。
2. `atmosphere/contents/420000000000000B/flags/boot2.flag`：启动标记。
3. `config/sys-patch/config.ini`：sysMMC 开启、emuMMC 关闭、日志和版本检查开启；16 个补丁选项中只启用 `ldr/noacidsigchk`，FS、ES、NIFM、NIM、SSL 的 15 项全部显式关闭。

不需要 overlay 或 toolbox 注册。启用后模块会自行生成 `config/sys-patch/log.ini`，后续应优先从该日志确认目标项是否成功、其他项是否 Disabled，再处理游戏包。此配置只限制该模块，不撤销或改变设备其他既有补丁。

此前官方组件发布 ZIP 下载遇到连接/SSL 超时。2026-10-25 用户进一步要求准备文件和 NSP 打包后，重试下载成功：发布 ZIP SHA256 `7a7cc1cc2f4395f26be88ca368ef225aadd61a48b5309aaa1859293d9f408207`。已核对 ZIP CRC、模块 PFS0/NSO/META 结构及程序 ID；模块 `exefs.nsp` SHA256 `6b22fa687e1c9a1ebe93cecd99ad36eca5d0d4988986a870dc67614cf592d9bd`。固定源码全部 16 个配置键均已覆盖：1 项启用、15 项关闭。

已准备 `build/Open-Saber-HOME-compat-20261025.zip`，其中 `sd-root/` 仅含上述三个文件，另附上游许可证、对应源码和精简说明。没有 overlay/toolbox、原始设备文件、游戏 NSP 或密钥。组件未经本机源码重建对比，当前证明来自固定上游发布下载和静态结构核对，不等于真机验收。后续游戏打包状态见 [README-HANDOFF.md](README-HANDOFF.md)。

影响范围是系统 loader 接受程序元数据时的 ACID 检查，不能承诺只影响 Open Saber。它针对已经确认的前置错误，不保证之后的游戏运行阶段已通过。停用可先移除新增的 boot2.flag，再完整重启；已写入当前会话内存的改变不会仅因删文件即时撤销。清理时只删除本次新增的三项和模块新生成的日志，保留原本存在的空配置目录。应用前仍须核对目标路径是否出现新文件，不能覆盖用户后来增加的内容。

用户此前要求不改系统，且项目规则禁止自动修改设备安全配置，因此最初仅准备本地候选。用户随后已明确授权这三项兼容修改，文件写入与读回校验已完成；没有执行远程重启或安装 HOME 入口。用户随后报告通过 Sphaira 创建的 HOME 入口已成功启动，历史 Builder4 完整 NSP 的失败状态仍保留。
