# Open Saber Switch 本地源码交接

历史接手基线：0.3.8-controls，2026-10-24。当前候选及设备状态见下节。

这是一份源码与工程交接，不是新的运行包。稳定主线、启动诊断 WIP 和 NSP Builder4 已分开。原生引擎可以复用已有 0.3.8 NRO，脚本/资源修改不必重新编译引擎。完整原生重建入口也已保留。

## 先看当前真实状态

- 2026-10-30 新候选 `0.3.48-intro3`（已更新设备，用户确认正式版片头正常流畅，源码随本次提交保存）：保留 vopt1 的封面延后、448×440 / 20fps、最多三帧后台预解码和原音轨/原时长；版本不启用片头计时，也不会覆盖已有诊断文件。用户已反馈 vopt1 明显更流畅；正式版已通过 FTP 替换并完整回读 SHA-256 校验；用户确认正式版片头播放正常且流畅，量化帧间隔来自相同播放路径的诊断候选。实际 PCK 的 31 组 RESULT/failures、诊断默认关闭/已有日志不覆盖、预取和停顿恢复、片头/封面加载/桌面绘图及资源审计通过；119 脚本匹配生成源码、完整 CJK 与原 PCM 音轨不变，原生程序复用 motion2。NRO SHA `bdf98758d7b18a6c506cc26514ce07b254b0deb5f4c9803acb6ec54cb6cb1db7`，包 `build/OpenSaber-0.3.48-intro3-switch.zip`，证据 `evidence/INTRO3-VALIDATION.json`。

- 2026-10-30 新候选 `0.3.47-vopt1`（已更新设备并完成真机帧间隔验证，优化源码随 0.3.48-intro3 提交）：基于真机 vdiag1 的片头帧不均与高 CPU 证据，片头期暂停主线程逐张封面加载，黑场进入加载页后恢复；用户视频由 896×880 / 24fps 重采样为严格相同比例的 448×440 / 20fps，4.906 秒时长和 PCM 音轨字节不变。后台线程最多提前缓存三帧，按音频时钟选择可显示帧，卡顿后跳过过时帧而不倒退；保留淡入淡出和预热顺序。保留有界诊断用于本候选真机复测，片头结束后写盘。实际 PCK 31 组 RESULT/failures、预解码/受阻恢复、封面延后、资源加载、重采样、分析器及桌面画面检查通过；119 脚本/原音轨/完整 CJK 与严格模块审计通过，原生程序复用 motion2。NRO SHA `ea2469b8b7992227c8c771603d24fdb216e15702ef8e0ce6f6c040eb25dcbde8`；证据 `evidence/INTRO-VOPT1-VALIDATION.json`。已通过 FTP 替换 `/switch/OpenSaber/OpenSaber.nro`，临时包和正式文件均完整回读并通过 SHA-256 校验；用户反馈明显更流畅；Switch 记录中 99/99 帧提交、无中途跳帧，帧回调间隔中位 48.768ms/p95 60.455ms/最大 61.287ms，67 个封面任务片头期间保持暂停，JPEG 解码中位 8.695ms；音频驱动异常计数未增加。该记录不是物理屏幕扫描或听觉延迟测量。

- 2026-10-30 当前诊断 `0.3.46-vdiag1`（独立版本、已上传设备，诊断工具随 0.3.48-intro3 演进保存）：用户反馈启动短视频卡顿，先测量瓶颈。源码识别为 896×880、24 fps、约 4.906 秒的逐帧 JPEG，画面实际高度约 480；当前按音频位置请求当期帧并丢弃来不及的帧。诊断版保留原画面帧/音频资源和调度逻辑，收集 JPEG 解码、主线程纹理提交、绘制回调间隔、音频时钟及原生 CPU 阶段计数；播放结束后才写入有界 `user://OpenSaber/Diagnostics/intro-latest.json`，不包含音画样本/手柄数据。桌面诊断夹具 12/13 项、原 PCK 片头/资源预热/预览测试均通过，119 脚本与生成源码一致，原片头帧/音频、完整 CJK 和原生程序不变，严格模块审计通过。诊断 NRO SHA `8e4969f790bea564efc986a3ae5317668ed3bcd9ea4082cef3251be0e5b5f770`，FTP 临时包及正式文件均完整回读校验；用户播放后已取回真实诊断：约 4.906 秒提交 54 帧、相邻绘制回调间隔中位 62.959ms/p95 244.622ms、JPEG 解码中位 30.261ms、纹理提交中位 7.604ms、原生 idle/消息队列/导航阶段平均 73.542ms；音频计数无异常，用户称声音正常。CPU 阶段包括 SceneTree、延迟消息和导航，尚不能归因于某个节点；绘制回调不是实际屏幕扫描。聚合证据 `evidence/INTRO-VDIAG1-VALIDATION.json`。绘制回调和原生计时为 CPU 观察，不等同真实屏幕刷新/GPU 完成或听觉输出。

- 2026-10-30 新候选 `0.3.45-start1`（已更新设备并真机确认可开始及双剑动作，源码随本次提交保存）：用户反馈两只 Joy-Con 已拆下且可操作菜单，开始时被误拦截；设备没有这次失败的实时六轴记录，具体 Switch 侧原因尚未证实。启动判断改为区分拆下的手柄连接与追踪暂未就绪：识别到双手已连接即可开始，未就绪手不产生挥剑判定并显示提示；连接拓扑不完整时再次按 A 可继续，Handheld 已连接仍拦截。状态检查不再重置归中；失败或追踪未就绪时仅保存不含动作样本的连接状态到 `user://OpenSaber/Diagnostics/start-latest.json`。实际 PCK 的 31 组 RESULT/failures 回归通过，主页 150 项（含真实适配器的等待/自动恢复/未就绪禁止判定与隐私检查）、Auto tilt 6206 项；118 脚本与生成源码一致，完整 CJK、严格模块审计及警告截图通过。包 `build/OpenSaber-0.3.45-start1-switch.zip`，NRO SHA `6b6fb45407de113db550fa3f5e1238ed15db384d5953792b748f8d2a0e30842f`；证据 `evidence/START1-VALIDATION.json`。已通过 FTP 替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件和正式文件均完整回读 104508982 字节并通过 SHA-256 校验；未保留旧包备份，私有传输记录为 `build/start1-device-update/device-update.json`。用户已在 Switch 上确认可以进入歌曲且双剑动作正常；该结果覆盖基本进入和双手响应，未测量精确角度、延迟或性能。

- 2026-10-30 新候选 `0.3.44-keys1`（已构建并更新设备，功能源码随 0.3.45-start1 提交）：用户确认在线 X 搜索/Y 下载、设置 X 应用/Y 恢复默认，按钮同步标注；键盘或设置弹窗独占输入。原 Plays 仅有一个按播放量的榜单，点击会重新加载同一列表，现按钮标为 Refresh popular 或 Show popular 并显示加载状态，同榜刷新不新增返回历史。修正原 Default 立即写盘：按钮和Y均先在内存恢复默认，X Apply 才保存，B/L/R可以取消。右下方向和 A/B 使用线条图标，说明文字为ASCII，避免特殊字形乱码；包含 nav2 逐项设置滚动、在线翻页及迟到响应焦点保护。HTTPS传输/策略和Auto等11个脚本与nav2逐字节相同。118个PCK脚本与生成源码一致，完整CJK与严格模块审计通过，复用motion2程序；31组RESULT/failures回归通过（导航150、主页137、电视布局70、Auto6206），全部23项设置默认/取消/持久化等140项、离线目录安全93、下载流程45项通过，主页/在线/设置桌面截图已检查。包 `build/OpenSaber-0.3.44-keys1-switch.zip`；NRO SHA `2373819898f16d3822d217e225481411af305a049669311cd3eec4ba62630ae6`；证据 `evidence/KEYS1-VALIDATION.json`。FTP恢复响应后复用已有临时文件，已替换 `/switch/OpenSaber/OpenSaber.nro`；临时文件和最终文件均完整回读104505078字节，SHA与本地NRO一致，不备份旧包。私有传输记录 `build/keys1-device-update/device-update.json`。尚待Joy-Con真机验收。

- 2026-10-30 新候选 `0.3.43-nav2`（已构建、未更新设备，功能源码随 0.3.45-start1 提交）：在线歌曲左摇杆上下选歌、左右按可见行数翻页并在需要时追加下一服务器页，A进入下载等操作，延迟返回不会抢走操作焦点或覆盖后续选择；原 Plays 改为 Popular，Search 为独立入口。设置从音量开始依屏幕顺序逐项导航并跟随焦点滚动，长按受控重复；禁用选项仍可看见，数字框、下拉框焦点清楚，仅当前焦点高亮，已开启开关不再全部染色。网络问题按用户要求不处理，HTTPS传输/策略与home2逐字节相同。118个PCK脚本与生成源码一致，完整CJK与严格模块审计通过，复用motion2程序；31组RESULT/failures回归通过（导航130、主页82、电视布局70、Auto6206），离线目录安全93、下载流程45项通过，在线/设置桌面截图已检查。包 `build/OpenSaber-0.3.43-nav2-switch.zip`；NRO SHA `d2b228224dfe63837440a749d3843e4ea01c5eeb2ac1d6bd72298ca34b10168e`；证据 `evidence/NAV2-VALIDATION.json`。设备仍为0.3.42-home2，尚待Joy-Con真机验收。

- 2026-10-30 合并候选 `0.3.42-home2`（已构建并更新设备，合并提交 `e4959d9`）：按用户在“重新设计手柄主页 UI”会话的明确请求，将 `feature/controller-home-ui` / `4c8947f` 合并到 `2320de3`。逐段解决冲突，保留Auto默认及带符号俯仰，同时保留主页Tab/左摇杆/快捷键、手柄未拆下的开始保护、无底板的紧凑提示和结算字体。7个Auto/Gyro/位置关键脚本与tilt6逐字节相同；主页独立脚本与指定分支一致。使用合并源码独立compose/export/assemble，复用motion2程序，118个PCK脚本匹配生成源码、完整CJK及严格161类资源审计通过。30组RESULT/failures回归通过且无SCRIPT ERROR（Auto6206、主页81、电视布局70），主页/警告/暂停Auto/结算桌面截图已检查。包 `build/OpenSaber-0.3.42-home2-switch.zip`，工程/PCK `build/project-0.3.42-home2-release` / `build/game-0.3.42-home2-release.pck`；NRO SHA `1543015bfe0ef7f708ccc7a63fa95b74e41f74d66dd0f82d7c4372b95d26af41`。证据 `evidence/CONTROLLER-HOME2-VALIDATION.json`。用户重启FTP后复用已有临时文件，已替换 `/switch/OpenSaber/OpenSaber.nro`；临时文件及最终文件均完整回读104490998字节，SHA与本地NRO一致，不备份旧包。私有传输记录 `build/home2-device-update/device-update.json`。尚待Joy-Con真机验收。

- 2026-10-29–30 手柄主页工作树（源码随本次提交保存、未部署）：从 `b1c1fbe` / `0.3.35-posepos1` 干净基线独立修改，未包含主仓库的 Auto tilt 工作。顶部 Tab 两侧 L/R 切换，在线和设置页保留 Tab；左摇杆上下选歌、左右翻页，灰色 L 摇杆和精简 A/B 说明直接叠加在三个 Tab 的右下背景，版本号位于左下，无不透明底栏；摇杆也覆盖难度、设置、在线、键盘、弹窗、暂停和结算方向操作，A 选择难度并开始，X 刷新、Y 二次确认删除；移除主页上传、退出、Play 和分页按钮。Handheld 连接状态或缺少有效左右跟踪时阻止开始；顶部提示加深色底并置于前景，加载前及实际开始前复查。设置页离开会放弃未 Apply 的更改；游玩/暂停 L/R 归位和 Y 控制模式保持原有行为。快捷刷新同时清理过期封面请求；结算页文字按电视页面尺度缩小。细节见 `DESIGN.md`。测试用 PCK 保留基线内部版本，不能当独立发行版；没有重建原生引擎或连接设备。桌面回归不能代表 Switch 手感和连接状态验收。

- 2026-10-30 当前候选 `0.3.41-tilt6`（已构建并更新设备，当前源码随本次提交保存）：用户反馈后仰归位仍朝前，确认tilt5的“强制水平朝前”是实现及测试预期错误。本版改为YZ平面带符号俯仰atan2(-u.z,u.y)，归位框架仅绕屏幕右轴旋转；后仰保留朝后、向下保留朝下，左右侧倾清零，不再将侧倾量换成朝前俯仰，也不插入水平半转。精确侧倒导致YZ投影为零时暂持旧俯仰，下一可观测样本完成一次；不新增静止门槛或持续重标定。保留Auto默认/第一项、L/R即时独立归位、Gyro自由跟随、Y位置模式及扫掠隔离。专项6206项通过，旧tilt5同用例失败3639项；最终PCK完整30组RESULT/failures通过且无SCRIPT ERROR，117脚本一致，唯一适配脚本改动为auto_tilt_center，其余变化仅版本和生成元数据；场景资源源码未变。完整CJK及严格160类资源审计通过，复用motion2程序。工程/PCK `build/project-0.3.41-tilt6-release` / `build/game-0.3.41-tilt6-release.pck`；包 `build/OpenSaber-0.3.41-tilt6-switch.zip`，NRO SHA `2a0baaeaa4fce0a0cbef5097af957efa628ed82554eedb729bb1538aab41568f`。证据 `evidence/AUTO-TILT6-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件均完整回读SHA一致，104475670字节，不备份旧包；私有传输记录 `build/tilt6-device-update/`。新候选尚待Joy-Con真机验收。

- 2026-10-29 当前候选 `0.3.40-tilt5`（已构建并更新设备，未提交）：用户要求每次归位左右回中，并将Auto设为第一项/启动默认。tilt4最短倾斜保留横向分量，现用重力约束加水平朝前的归位约定，保留上下仰角，精确朝下保持朝下；不恢复tilt3距竖直11.5度的按钮面参考切换。精确上下极点没有水平朝向，完整滚转框架不能在强制剑轴朝前时保证跨极点连续，剑轴本身连续。启动即启用Auto代际，X顺序Auto/Diagonal/Up/Forward/Down；L/R即时独立重置、随后Gyro自由跟随、Y位置模式与清扫掠保留。专项3285项，旧tilt4按新约定失败886项，含实际X/L/R及左右Gyro后再次归中；最终PCK完整30组RESULT/failures通过，117脚本与生成工程一致，仅两个适配脚本及版本文字相对tilt4改变，完整CJK和严格160类资源审计通过。复用motion2程序，不改积分器/原生fusion/评分。工程/PCK `build/project-0.3.40-tilt5-release` / `build/game-0.3.40-tilt5-release.pck`；包 `build/OpenSaber-0.3.40-tilt5-switch.zip`，NRO SHA `b89c3dad28b4c07e3fc20d4f11098637f0afa545a3651bac92d2e22bfc073b3d`。证据 `evidence/AUTO-TILT5-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件均完整回读SHA一致，104475382字节，不备份旧包；私有传输记录 `build/tilt5-device-update/`。2026-10-30用户实测仍拒绝：向后倾斜归位被转向前方。tilt5把“左右回中”误解为强制水平朝前，测试预期也包含同一错误，不能视为需求通过；正在修正为带符号俯仰。

- 2026-10-29 当前候选 `0.3.39-tilt4`（已构建并更新设备，未提交）：用户确认tilt3倾角大体可用，但向内倾斜会前后反向，且Y模式剑柄不移动。旧算法强制剑轴水平投影向前并在距直立约11.5度切换参考，现改用以直立握姿为参考的最短重力倾斜旋转，保留前后/内外符号；精确倒置仍采用确定X轴半转，不宣称重力可解绝对水平朝向。按本次用户反馈撤销此前Auto固定握持点，恢复与原方向相同的虚拟手臂及Y动态肩高/Accel/原肩轴位置逻辑。切Y不重设倾角，归位与切模式继续清扫掠；纯加速度位移不能切击。相同1848项Auto测试旧tilt3失败502项、新包全部通过，含实际X/L/R/Y、原生历史Gyro跟随、可见剑方向/剑柄位移及原路径同姿态对照。最终PCK完整30组RESULT/failures通过，117脚本与生成工程一致，仅两个适配脚本及版本文字相对tilt3改变；完整CJK和严格160类资源审计通过，复用motion2程序，未改积分器/原生fusion/评分。工程/PCK `build/project-0.3.39-tilt4-release` / `build/game-0.3.39-tilt4-release.pck`；包 `build/OpenSaber-0.3.39-tilt4-switch.zip`，NRO SHA `ab3e93d657e4da018d4e143155b393fa81257823f0414a3a162728e3c4655558`。说明 `game/docs/AUTO-TILT.md`，证据 `evidence/AUTO-TILT4-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件均完整回读SHA一致，104475174字节，不备份旧包；私有传输记录 `build/tilt4-device-update/`。用户随后反馈向上后仰仍异常、向下归位会朝上/朝后。已通过FTP只读获取本次日志：tilt4的57条状态采样均为Diagonal，没有Auto记录；源码每次启动默认Diagonal且不持久保存X选择，主菜单X也不生效。本次现象与固定斜前方归位吻合，不能据此确认Auto已修复或断言其失败；下一步进入歌曲后明确选Auto再复测。聚合证据 `evidence/AUTO-TILT4-DEVICE-ANALYSIS.json`，原始日志仅在ignored `build/tilt5-investigation/private/`。

- 2026-10-28 当前候选 `0.3.38-tilt3`（已构建并更新设备，未提交）：用户明确要求快节奏游戏优先响应主动Auto归位，撤销tilt2的160ms/4采样静止窗口及gyro、模长、方向稳定门槛，使用当前新鲜有限非零身体轴加速度即时估算倾角，每次主动L/ZL、R/ZR覆盖对应手，允许仍新鲜的同一采样再次归位；完成后不等待稳定数据再后台改角度。仅数据缺失/过期/非有限/近零或姿态无效时暂用回退，下一有效样本补上一次。动态加速度可能造成倾角偏差，按用户约定可重复调用，不宣称物理精度。暂停页tilt applied表示已应用估算。固定可见握持点、原四方向、Gyro/Accel积分器、评分与详细日志默认关闭保持不变。Auto专项1024项通过，包括真实输入链中运动归位当次完成、重复覆盖及右手扫掠不受左手重置影响；最终完整30组RESULT/failures、117脚本/完整CJK及严格160类审计见 `evidence/AUTO-TILT3-VALIDATION.json`。复用motion2原生程序。工程/PCK `build/project-0.3.38-tilt3-release` / `build/game-0.3.38-tilt3-release.pck`；包 `build/OpenSaber-0.3.38-tilt3-switch.zip`，NRO SHA `61a6a43c219c0504800a36a99ff7f83526b781308d03fec1c59ef534ab9b5492`。说明 `game/docs/AUTO-TILT.md`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时与最终文件完整回读SHA一致，104475430字节，不备份旧包。首次上传后FTP无响应，重启后校验并复用已有临时文件完成替换，私有传输记录 `build/tilt3-device-update/`。tilt2未部署；当前tilt3待真机验收。

- 2026-10-28 新候选 `0.3.37-tilt2`（已构建，未提交、未更新设备）：针对用户实测Auto只回正左右、上下未更新，旧0.3.36包复现held回退错误结束pending，后续新重力不再应用；另发现依赖原生融合姿态的世界轴稳定性会拒绝稳定身体轴加速度。现在旧参考只作临时估计，保留pending，下一可信身体轴重力自动完成一次倾角校准，无需再次L/R；新鲜倾角直接由身体轴重力与现有相对姿态求解，完成后不持续重标定。暂停页独立显示左右手estimating/gravity applied，已有每秒性能摘要补充校准状态/来源/倾角，详细传感器日志仍默认关闭。固定可见握持点、原四方向、Gyro/Accel积分器与评分保持不变。旧包合成40.107度偏差不修正，新包同用例降至0；这是数学复现而非设备精度。最终PCK30组RESULT/failures通过（Auto961、展示297、输入31），117脚本/完整CJK及严格160类审计通过，复用motion2原生程序。工程/PCK `build/project-0.3.37-tilt2-release-r3` / `build/game-0.3.37-tilt2-release-r3.pck`；包 `build/OpenSaber-0.3.37-tilt2-switch.zip`，NRO SHA `652ad28e492ec7b6a2ff3b5fd6c5803944641f44f291316367a003ad1577f9d7`。说明 `game/docs/AUTO-TILT.md`，证据 `evidence/AUTO-TILT2-VALIDATION.json`。设备仍为tilt1，尚待真机验收。

- 2026-10-28 新候选 `0.3.36-tilt1`（已构建并更新设备，未提交）：按用户新增需求在X循环末尾增加Auto tilt；已明确选择固定左右初始可见握持点、仅方向跟随体感。L/ZL、R/ZR分别即时归位，水平参考归前，重力估计上下倾角/滚转。只在归位/首次参考取得时设置框架，之后沿用原Gyro逐样本跟随，不做持续重力拉动；无参考显示waiting，强挥动用既有倾角估计。4个原方向与Y选择保留，Auto不使用Y的位置辅助，离开Auto恢复。候选向量每手独立归一化，窗口160–400ms、至少4个不同采样、最多32条；已有设备静稳左约0.82右约1的标度差异已处理，低观察帧率覆盖；旧日志一段两手可取参考，另一段未强制通过门槛。首次参考晚到保持原水平参考、避免重复应用转动；切框架发布独立代际、清理旧扫掠，固定握持用实际Hilt中心与tip−hilt旋转杠杆。最终PCK30组RESULT/failures通过（Auto943、原方向5797、展示297、输入31），117脚本/完整CJK及严格160类审计通过。复用同一motion2原生程序，未改Gyro/Accel积分器、原生fusion设置或评分，不持久保存校准，详细传感器日志仍默认关闭。工程/PCK `build/project-0.3.36-tilt1-release` / `build/game-0.3.36-tilt1-release.pck`；包 `build/OpenSaber-0.3.36-tilt1-switch.zip`，NRO SHA `25e833a2e14ea4018f9cf857cd174595d094e29b76572386ac429231d0e53cc5`。说明 `game/docs/AUTO-TILT.md`，证据 `evidence/AUTO-TILT1-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件完整回读SHA一致，104474550字节，不备份旧包；FTP重启后继续已有临时文件，现有NRO的覆盖/删除曾被拒绝，用户对游戏按X完全关闭后替换成功。私有传输记录 `build/tilt1-device-update/`。内部r1/r2/r3仅为开发验证，原长后缀超过NACP长度限制，最终统一短版本名tilt1；真机角度/手感/性能尚待验收。

- 2026-10-28 新候选 `0.3.35-posepos1`（已构建并更新设备，最终源码随本次提交保存）：按用户澄清修正验收条件：不同模式归位后回到同一最终剑姿，可见剑柄/剑尖应一致，而非强制不同中立朝向位于同点。旧最终0.3.34实际回调复现Down与Forward都回前方、稳定1秒后Dynamic剑柄Y仍相差约0.335游戏单位。虚拟手臂/肩高改为统一读取最终游戏姿态，撤回0.3.34模式专属常量平移，保留原Diagonal基线和0.3.33前/下运动轴修复。专项重写为不同接近路径到同一完整世界剑姿，并继续共同绝对轨迹，双手、两种模型、位置/旋转微调和三控制模式共5797项通过；端点/公共轨迹差异仅约1e-7游戏单位（浮点一致性，不是真实物理精度）。最终PCK29组RESULT/failures、116脚本/完整CJK及严格160类审计通过；重力、Gyro、加速度及评分辅助9个关键脚本与0.3.34逐字节一致，复用同一motion2纯程序。工程/PCK `build/project-0.3.35-posepos1-release` / `build/game-0.3.35-posepos1-release.pck`；包 `build/OpenSaber-0.3.35-posepos1-switch.zip`，NRO SHA `a78ea7d70800d3ac22ac7b18e204da6a8945825f6044187637d2f1dd55cf4077`。说明 `game/docs/POSE-POSITION-INVARIANCE.md`，证据 `evidence/POSEPOS1-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件完整回读SHA一致，104466550字节，不备份旧包；私有传输记录 `build/posepos1-device-update/`。尚待Joy-Con真机验收；按用户要求不调整重力。

- 2026-10-28 新候选 `0.3.34-grip1`（已构建并更新设备，未提交）：补齐0.3.33中仅验证控制器原点、未验证可见剑柄中心的遗漏。实际Hilt_Mesh带−0.03本地Y偏移，LightSaber有0.023本地Z偏移和原旋转；旧包Up/Down可见剑柄中心在游戏坐标相差约0.099单位。现在按模型/用户微调计算中立显示旋转的常量平移补偿，所有方向共享原Diagonal的可见握持锚点，摆动内补偿量不变，不增加位置追踪或修改评分门限。最终PCK29组RESULT/failures通过，姿势/可见剑柄专项1667项，覆盖双手、两种剑模型、位置和旋转微调；116脚本/完整CJK与严格160类审计通过，复用同一motion2纯程序。包 `build/OpenSaber-0.3.34-grip1-switch.zip`，工程/PCK `build/project-0.3.34-grip1-release` / `build/game-0.3.34-grip1-release.pck`，NRO SHA `b1962a98ea7fa112af9f72058b8a036c11cbe5a6b8c769eb313542c3316dea68`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件和最终文件完整回读SHA一致，104467222字节，不备份旧包；私有传输记录 `build/grip1-device-update/`。证据 `evidence/GRIP1-VALIDATION.json`，说明与重力辅助后续方案 `game/docs/GRIP-ANCHOR-AND-GRAVITY.md`。本版没有实现重力辅助姿态融合；Gravity可约束倾斜但不能提供可靠XYZ位置/绝对水平朝向，不能把现有短窗Accel辅助当6DoF。桌面验证不能代替真机验收。

- 2026-10-28 新候选 `0.3.33-center1`（已构建并更新设备，未提交）：同步修复正前/正下归位完整运动坐标系，旧包已复现正下横向反转（单位向量预期+0.247404、实际−0.247404）、正前横摆消失（实际约0）。输入先转换为选中握姿的屏幕参考运动，剑的本地偏转校正独立用于显示/碰撞；虚拟手臂与肩高只用相对运动，归位不再因显示偏转产生中立手位偏差。近180°用户微调改atan2精确构造校正。四姿势、双手、24种正置换及RAW/TRANSPOSED、极端微调、Gyro往复、实际三种控制模式链及单手归位断扫掠专项1571项通过；最终PCK29组RESULT/failures通过，展示控制288项，116脚本/完整CJK及严格160类模块审计通过。复用同一motion2纯程序，不改六轴积分/滤波/评分，含此前preview1修复。工程/PCK `build/project-0.3.33-center1-release` / `build/game-0.3.33-center1-release.pck`；包 `build/OpenSaber-0.3.33-center1-switch.zip`，NRO SHA `6b96831aab4ef3b7c2ff695a0857019149645fdada4793bfdc46465108117ac6`。说明 `game/docs/RECENTER-FRAMES.md`，证据 `evidence/CENTER1-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件均完整回读SHA一致，104466630字节，不备份旧包；首次FTP应答超时后用户重启服务，继续校验临时文件并完成替换，未重复上传，私有传输记录 `build/center1-device-update/`。这是桌面数学/场景回调验证，Joy-Con握姿与实际手感尚待真机验收；未新增任意握姿滚转自动标定。

- 2026-10-27 新候选 `0.3.32-preview1`（已构建并更新设备，未提交）：修复外部歌曲选中时主线程同步定位压缩预览的阻塞。报告音频的43.5秒在固定桌面引擎每次定位约1.30–1.34秒，相邻偏移仅1–3ms；封面/载入约1–7ms。新单工作线程从零顺序解码、丢弃起点前样本，最多保留20秒PCM16预览，从零快速播放；最多两段/8MiB缓存，切歌/离开菜单取消，结果代际与可见性核对，整曲及正式游玩时钟不改。最终PCK28组RESULT/failures通过，实际音频预览17项、实际菜单8项通过（选择回调约0.63ms、准备时最长帧间隔约9.7ms），116脚本/完整CJK及严格160类审计通过。复用同一motion2纯程序。工程/PCK `build/project-0.3.32-preview1-release` / `build/game-0.3.32-preview1-release.pck`；包 `build/OpenSaber-0.3.32-preview1-switch.zip`，NRO SHA `d6847ac4e683984fab0ba0db6e845134350ee0d1c48509dc70f6c5018785c18d`。说明 `game/docs/SONG-PREVIEW.md`，证据 `evidence/PREVIEW1-VALIDATION.json`。实际用户音频仅用于ignored build隔离验证，不打包。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件和最终文件均完整回读SHA一致，104465638字节，不备份旧包；私有传输记录 `build/preview1-device-update/`。桌面结果和文件传输不能替代Switch时延/IO验收。

- 2026-10-27 新候选 `0.3.31-recent1`（已构建并更新设备，源码随本次提交保存）：排序新增 Recently Played，成功开始歌曲时保存最近游玩时间，含中途退出及重玩；选择/预览/加载失败不记入。沿用 play_count.json，增加保留字段且通关次数只累计难度键，旧计数不变；旧历史无时间，不推测先后，未知及同时间保留普通曲库顺序。最近游玩视图回菜单自动刷新，与现有分页共用当前列表。含此前home1改动。最终PCK27组RESULT/failures通过，最近游玩专项19项，115脚本/完整CJK一致，严格160类模块审计通过。复用同一motion2纯引擎，无原生重建。工程/PCK `build/project-0.3.31-recent1-release` / `build/game-0.3.31-recent1-release.pck`；完整包 `build/OpenSaber-0.3.31-recent1-switch.zip`，NRO SHA `5cee06a8452ea4807839862632d98b6b8a31931182354dcc92343deb8bb51dff`。证据 `evidence/RECENT1-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件及最终文件均完整回读SHA一致，104460742字节，不备份旧包；私有传输记录 `build/recent1-device-update/`。桌面验证和文件传输不能代替真机验收。

- 2026-10-27 新候选 `0.3.30-home1`（已构建，本轮未提交、未更新设备）：主页面顶部仅保留 Settings、Local upload、Online songs、Exit 四个按钮，不加额外外框/文案；右侧只放等比封面和有界换行详情，底部集中 Refresh/Delete/Play，版本号独立页脚。Search活动词留在按钮内部截断。主页面左右阅读序列同步调整；歌曲列表增加Prev/Next及页码，右摇杆Y拨动或Page Up/Down按完整可见行数翻页（当前8项），选中新页首项，首尾限位；松回0.25后重新使能，触发0.65，按住不连翻。弹窗、键盘、设置、游玩和加载时不接管分页；归位及X/Y用途保留。最终PCK26组RESULT/failures通过；分页/布局61项主机回归、63项实际OpenGL（含顶部按钮点击和分页滚动）通过，使用37项自制元数据并保存6张截图。115脚本/原始完整CJK与严格160类资源审计通过；复用同一motion2纯程序，不重编引擎。最终工程/PCK `build/project-0.3.30-home1-release` / `build/game-0.3.30-home1-release.pck`；完整包 `build/OpenSaber-0.3.30-home1-switch.zip`，NRO SHA `5d1eddde09164abeec78e7a79dc6fefe78e8a0907f10f18015024fff0fc43cb5`。规范 `DESIGN.md`，证据 `evidence/HOME1-VALIDATION.json`。真机效果尚未验收，测试歌曲列表只存在于隔离的桌面运行，不进入交付/设备库；dev预览不是最终包。

- 2026-10-27 新候选 `0.3.29-nav1`（已构建，本轮未提交、未更新设备）：主页面左右焦点按实际视觉行从左到右、从上到下排列：Local upload、Online songs；Search、排序；歌曲、难度；Delete、Settings；Refresh、Play、Exit。左键反向循环，原有隐藏/禁用跳过及上下列表选择、A快捷流程保留。按真实坐标和实际方向键完成63项导航检查，原输入31项、TV布局66项、展示/控制286项回归通过；114脚本/原始完整CJK与严格159类资源审计通过。复用同一motion2程序，不重编引擎。最终工程/PCK `build/project-0.3.29-nav1-release` / `build/game-0.3.29-nav1-release.pck`；完整包 `build/OpenSaber-0.3.29-nav1-switch.zip`，NRO SHA `632dcb3b4ebe4219f77bb1cecc6b27c3eeb82942ff816a0004bf38939c2e8c46`。规则更新至 `DESIGN.md`，聚合证据 `evidence/NAV1-VALIDATION.json`。真机导航尚未验收。

- 2026-10-27 新候选 `0.3.28-ui1`（已构建，源码随本次提交保存，未更新设备）：主菜单、暂停、下载/完成、设置、上传、搜索键盘、删除确认和结算统一深色底/青绿色焦点；列表失焦保留暗色选择，复合下载源卡片说明跟随焦点变深色，结算 Repeat/Main Menu 改为同款2D按钮并按实际焦点执行A，默认Repeat。设计与页面覆盖写入根目录 `DESIGN.md`。L/ZL、R/ZR分别归位同侧，按住及肩键/扳机重叠不重复触发；X在游玩/暂停循环现有斜前方、正上、正前、正下，并立即归位双手/清扫掠，Pose固定默认Gyro，Y保留三模式。难度列表基于difficulty，非Standard加玩法后缀；本地/在线封面按内容识别，在线补PNG/JPEG扩展名，保持尺寸与URL边界。最终PCK25组RESULT/failures、286项专项（203控件、5类自制PNG）、93项目录边界回归通过；114脚本/完整原始CJK与严格159类资源审计通过，13个当前页面状态及8张改前截图已记录。复用同一motion2纯程序，未重编引擎。最终工程/PCK `build/project-0.3.28-ui1-release-r3` / `build/game-0.3.28-ui1-release-r3.pck`；包 `build/OpenSaber-0.3.28-ui1-switch.zip`，NRO SHA `87554da440ca19ee7fb96d6b4fbb0833e07d44b885678200c660436972dccf2d`。聚合证据 `evidence/UI1-VALIDATION.json`；真机效果尚未验收。build/ui1中的dev/r2和失败桌面截图尝试仅供诊断，不能替代r3最终包；用户日志/第三方歌曲未进入交付。

- 2026-10-27 新候选 `0.3.27-walls1`（已构建并更新设备，源码随本次提交保存）：Settings 在 `Bombs Enabled` 下新增默认开启的 `Hide Center Walls`；旧配置缺键也默认开启。生成墙体前跳过覆盖中间两条轨道 `[1,3)` 的整面墙，包含宽墙与上方墙，不生成不可见碰撞；完全在两侧的墙保留，关闭开关恢复全部墙体。沿用 Apply 保存、B 取消、Default 恢复，V2/V3/V4 共用入口。复用 motion2 纯引擎 SHA `66b5f9d7dd2157171b6c69dfa8f10d01e02a9dba2013884463df7a124c49afd7`，未启动 Container、未修改缓存身份。最终PCK24组RESULT/failures通过，专项88项并完成桌面OpenGL设置截图；113脚本/原始完整CJK及严格157类资源审计通过。完整包 `build/OpenSaber-0.3.27-walls1-switch.zip`，NRO SHA `1ef7ebf8b95ecc97d175bb36c845c11626e9dc57767ed82f6f5464ca6baea536`，工程/PCK `build/project-0.3.27-walls1-release` / `build/game-0.3.27-walls1-release.pck`。实现说明 `game/docs/CENTER-WALLS.md`，聚合证据 `evidence/WALLS1-VALIDATION.json`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时与最终文件均完整回读SHA一致，104441910字节，不备份旧包；私有传输记录 `build/walls1-device-update/`。真机画面尚未验收；用户日志/歌曲未进入交付。

- 2026-10-27 新候选 `0.3.26-motion2`（已构建并更新设备，源码随本次提交保存）：修复六轴每帧只取最新一条的链路，原生有界读取最多17条历史，按序号排序/去重并独立处理双手代际；脚本逐样本积分及小角修正，缺失历史重新建立参考并切断碰撞扫掠，L/R立即归位保留。默认关闭高容量六轴采集，显式开启最长120秒；每秒有界性能摘要写入已有后台 timing 日志，记录原生读取、物理/脚本、绘制/swap及输入处理统计。未改变GLthread、判定门限或Mesa缓存格式，显示更新仍受渲染帧率限制。当前游戏版本与NACP统一为0.3.26-motion2。新的原生程序SHA `66b5f9d7dd2157171b6c69dfa8f10d01e02a9dba2013884463df7a124c49afd7`，保留同一Mesa26 SDK/缓存身份；实际29模块匹配、ELF/NRO载入段与标识一致，严格157类资源审计无阻断。最终PCK23组RESULT/failures通过，113脚本与生成/canonical一致、完整CJK哈希正确；原生历史测试Mac ASan/UBSan和Linux各21项通过。左右镜像60秒合成多轴轨迹在30/60/120FPS均处理12000样本，最大约0.0083°；实际游戏回调测试无重复积分/额外挥击。这些不是Switch物理精度、帧率或手感验收。工程/PCK `build/project-0.3.26-motion2-release` / `build/game-0.3.26-motion2-release.pck`；完整包 `build/OpenSaber-0.3.26-motion2-switch.zip`，NRO SHA `3e476fdfefb17d778d5d92138581d3a562622ce1349a84cf49d815029ca45827`。纯引擎/ELF在 `build/motion1/native-final/`，Apple Container已停止并注销运行服务，无登录启动项。实现与限制 `game/docs/MOTION-HISTORY.md`，聚合证据 `evidence/MOTION2-VALIDATION.json`；原始用户日志未打包。 已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时与最终文件均完整回读SHA一致，104440454字节，不备份旧包；私有传输记录 `build/motion2-device-update/`。真机手感及性能尚未验收。

- 2026-10-27 新候选 `0.3.25-load1`（已组装并更新设备，源码随本次提交保存）：把主界面的共享材质/粒子预热移到短视频之后、主界面之前。静态 Logo、短视频比例/圆角/淡入淡出保持原实现；视频完成后先在禁用3D的状态下呈现居中进度条及下方 `Loading game resources…` 文案，再恢复真实3D绘制完成85个预热批次。进度按完成批次更新至100，之后才撤下遮罩、开放菜单并开始预览音乐。A/B 不跳过启动加载；点 Play 的歌曲数据/音频加载和 B 取消行为保留，重玩不重复预热。复用 `engine-mesa26` 纯程序 SHA `a766d1e7b073cd10c8ad8b5cab70530fdd90326af406f0d267aa0929854999f0`，未重编引擎、未启动 Container。最终PCK的22组 RESULT/failures、112脚本/完整CJK及严格资源模块审计通过；桌面OpenGL启动专项和截图确认条居中、下方文案、实际进度填充、遮挡/音频时序正确，不能当Switch GPU/性能验收。工程/PCK `build/project-0.3.25-load1-release` / `build/game-0.3.25-load1-release.pck`；包 `build/OpenSaber-0.3.25-load1-switch.zip`，NRO SHA `90686af75673c8698909bcb00a7aaf458cb558ea9e37bbead986516210c1e6ef`。已通过FTP替换 `/switch/OpenSaber/OpenSaber.nro`，临时和最终文件均完整回读SHA一致，104426118字节，不备份旧包；私有记录 `build/load1-device-update/`。真机运行效果尚未验收。说明 `game/docs/STARTUP-LOADING.md`，聚合证据 `evidence/LOAD1-VALIDATION.json`。

- 2026-10-27 新候选 `engine-mesa26` / `0.3.24-mesa26`（方案 B，基于 main `c848f6e` 独立实现，源码随本次提交保存）：固定 `danfromtico/mesa-switch` 的 Mesa 26.2.4 提交 `0ff52079ca9e9e837ed27eb95a8d239f439a1864`，保留 Godot GLES Compatibility / 原生 NVC0，不启用 Zink/NVK，不提取另一分支方案 A 代码。社区原有缓存保存编译输出，TF 映射由恢复的信息重新生成；项目 Mesa 补丁只增加总调用/机器码命中/纯编译时间及 SO 分项计数。独立 SDK 通过绝对静态库路径和 SCons `_LIBFLAGS` rescan group 接入，实际链接图无旧 Mesa/drm_nouveau；新构建身份 `5c5067f5d23ddf383e29980f035217eb3f1627b9b354f82165b6210a3c0957c2` 同时隔离驱动与 Godot 缓存，驱动目录为 `sdmc:/switch/OpenSaber/Cache/mesa26`。NX 按实际绘制编译变体，缓存损坏有界回退；日志提供程序二进制与 NVC0/SO 命中、编译耗时。源码 12911 文件一致、实际 29 模块与原基线一致、157 类严格资源审计无阻断，最终 PCK 的 112 脚本/完整 CJK 哈希及 22 组 RESULT/failures 通过，Mac/Linux 程序缓存边界各52项通过。粒子测试等待改为真实时钟，未改粒子效果；保留之前的时钟失配失败记录。ELF/NRO 三载入段及构建标识一致，原启动修复保留。包 `build/OpenSaber-0.3.24-mesa26-switch.zip` / NRO `build/OpenSaber-0.3.24-mesa26.nro`，NRO SHA `4dc908c33f53fa17dd75ec4a5ade9c80cdce805afdadb0e42a6b0e0739a992da`；纯引擎/ELF 在 `build/mesa26/native-return/`。已停止并注销 Apple Container 运行服务，未配置登录启动项。已通过 FTP 替换 `/switch/OpenSaber/OpenSaber.nro`，临时文件与最终目标均完整回读 SHA 一致，104423430 字节，不备份旧包；私有传输记录在 ignored `build/mesa26-device-update/`。真机画面、稳定性和冷/暖启动收益仍未验收；首次须建立新缓存。源码入口 `native/mesa26/README.zh-CN.md`，聚合证据 `evidence/MESA26-VALIDATION.json`。`native/engine` 中的历史生成工程未用于本候选，实际构建使用独立目录。

- 2026-10-26 当前候选 `0.3.21-stage2`（已更新设备，本轮源码随本次提交保存）：通用 V3 颜色/亮度事件盒投影到 13 个方框与五个灯光通道，基础灯光通道保留优先级；按源旋转插值活动时长优先映射近处，保留作者停顿，不按歌名特判。熄灯时保留原暗灰框体，不新增发光 shader；切歌/重玩/菜单恢复原始材质、清理轨道与 Tween，旧 type-8 与 events 开关行为保留。用户提供的 Shut Up And Dance 五个难度整曲 60Hz 回放均通过，近处首两框运动由约 21.33/13.70 秒变为 114.12/96.52 秒；补充颜色/亮度而非宣称复刻 EDM 环境。直接 V4 事件盒、色彩增强调色板、平移和精确频闪淡出仍未实现。最终 PCK 的 22 组 RESULT/failures 全通过（颜色专项 19 项），112 个脚本与生成/canonical 一致，完整 CJK 哈希及严格模块审计通过；桌面 OpenGL 180 帧预览已检查，不等同 Switch GPU/性能验收。复用同一 engine-start1，无原生重编、评分/体感/音频时钟修改。包 `build/OpenSaber-0.3.21-stage2-switch.zip`，最终工程/PCK 为 `build/project-0.3.21-stage2-release` / `build/game-0.3.21-stage2-release.pck`。已通过 FTP 替换 `/switch/OpenSaber/OpenSaber.nro` 并完整回读 SHA 校验，按用户约定不新增旧包备份；私有传输记录在 ignored `build/stage2-device-update/`。说明见 `game/docs/STAGE-COLORS.md`、`game/docs/STAGE-ROTATION.md`，聚合证据 `evidence/STAGE2-VALIDATION.json`；原始用户歌曲/音频未进入交付。新版真机运行效果尚未验收。

- 2026-10-25 Shut Up And Dance 舞台专项分析（未改运行包）：用户提供的 285e8 五个 Standard 难度为 V3.0/V3.1、128 BPM、EDMEnvironment，均有 658 颜色事件组/189 旋转事件组，仅 25 条 basic type-0 灯光、无 type-8。当前 PCK 的真实 Map/EventDriver 回放均进入 v3_boxes，编译 4478 键/13 方框；但 196.875 秒中近处第 1/2/3 框仅移动约 21.3/13.7/4.75 秒，长旋转集中到远处第 9/10 框（各约 114.1 秒），第 7/8 框各一次 90° 跳变视觉上近似不变。V3 颜色事件盒仍完全未投影；组按数字 ID 均分到固定方框，未使用 EDM 环境实际布局；方框原材质为无自发光暗灰。已有“任意框发生运动”的回归无法证明整体舞台观感已兼容。聚合证据 `evidence/SHUT-UP-STAGE-ANALYSIS.json`，完整局部回放在 ignored `build/shut-up-stage-audit/`；无原始歌曲/音频进入交付，未做 Switch 像素验收。下一步应补颜色/亮度事件盒与面向可见区域的组映射，并检验近处各框覆盖率。
- 2026-10-25 当前候选 `0.3.20-sync1`（源码已保存、已更新设备）：普通方块/炸弹/链节/弧线的节拍目标面与时机评分统一至虚拟剑刃附近 z=-0.8 m，墙保留身体参考面 z=0；位置按统一、单调的插值引擎播放时钟重算，不再累加每帧 delta，暂停/重玩分别保持/重置时钟。处理顺序为 pose -90 → 游戏时钟 -80 → 物件 -60 → 剑刃碰撞 0。原方向/中心公式、倍率及体感门限未改，仍未测得或校准实际声音输出延迟。时序日志改由有界后台工作线程写盘，正常游玩/暂停不等待慢 SD I/O，切歌前和退出时收尾；新增直接计分分项。独立 V4 灯光 JSON 预解析预算由 25 万改为有界 100 万结构元素，8 MiB/48 层保护及游戏对象/链展开限额保留，解析后释放未渲染的数组；并非新增 V4 event-box 灯光支持。实际最终 PCK 的 21 组回归 RESULT/failures 全通过，实际碰撞/时钟 30 项、后台写盘/阻塞工作线程 26 项、灯光预算 11 项、安装器 133 样本/885 项；111 个脚本与 canonical 一致、完整 CJK 哈希与严格模块审计通过。已读取设备现有 7 首 V4 的谱面 JSON（未下载音频），36 个可识别难度全部解析通过。配置目录清点 23 首（7 V4/16 V2 元数据）均可解析，实际菜单在主机回放含内置曲共 26 项，未证明此目录漏读，也不代表已查看真机列表像素。详见 `game/docs/SONG-SYNCHRONIZATION.md`、`evidence/SYNC1-VALIDATION.json`、`evidence/V4-LIBRARY-AUDIT.json`。复用 engine-start1；最终包 `build/OpenSaber-0.3.20-sync1-switch.zip`，已通过 FTP 替换 `/switch/OpenSaber/OpenSaber.nro` 并完整回读 SHA 校验，按用户约定未新增旧包备份，传输记录在 ignored `build/sync1-device-update/`。最终生成工程为 `build/project-0.3.20-sync1-final`、PCK 为 `build/game-0.3.20-sync1-final.pck`，a2/a3 均为已淘汰中间版本。真机音画/体感时延与性能尚未验收。
- 2026-10-25 真机时序分析完成（只读获取日志/谱面，未修改设备或判定）：最后一首 90 BPM 的 212 个 V2 方块全部匹配到记录，保留完整 begin/end、无丢行；193 次同色接触中 183 次早于谱面时刻，左右手中位 -141.678/-130.432 ms，接触中心 z 中位 -0.773 m、剑尖 z 中位 -0.867 m，空间提前量约 128.8 ms。接触时位置对播放时钟偏差中位 +8.9 ms，分段未呈单调累积漂移；8 次 input-motion 拦截最终均命中，18 次漏击没有拦截记录。音频异常计数均 0，但实际听觉输出延迟仍未测得。诊断同步 SD 写盘中位 13.745 ms、本首最大 62.99 ms，是需要移除的新增开销；累计 174.386 ms 是本首首个 status 前已有最大值，不能误报成本首最大值。依据匹配谱面与舍入姿态重建，部分 50 多分切击时机分已满，另有方向/中心损失；分项是重建而非原始分项日志。聚合证据见 `evidence/TIMING1-DEVICE-ANALYSIS.json`，原始用户日志/谱面仅在 ignored、权限受限的 `build/timing1-device-analysis/`。下一步应先移出主线程诊断 I/O，再统一虚拟击打区域/评分参考与音乐驱动位置；不能直接套用所有歌曲固定 130ms。
- 2026-10-25 当前候选 `0.3.19-timing1`（源码已保存、已通过 FTP 更新）：补充普通方块接触/漏击/实际门限拒绝/经过 z=0 参考面时序，记录引擎播放时间差、方块位置误差与双剑可见/碰撞端点，另有每秒音频状态、帧窗口最大值和日志自身写入耗时。原判定门限、评分、光剑几何、音频时钟均未改；不声称已修复时延或测得实际听觉延迟。两份滚动 JSONL 各不超过 256 KiB、内存队列 64 KiB、每秒最多 64 行，碰撞回调不直接写盘；既有高容量六轴记录仍未开启。目录为 `SD:/config/GodotNXProbe/OpenSaber/Diagnostics/timing-{latest,previous}.jsonl`。已有自动分析工具 `tools/analyze_timing.py`，格式/限制见 `game/docs/TIMING-DIAGNOSTICS.md`。实际 PCK 的 19 组回归 RESULT/failures 全通过，时序专项 21 项、汇总器合成样本检查通过，110 个脚本与 canonical 一致、完整 CJK 哈希和严格模块审计通过；复用 engine-start1。包为 `build/OpenSaber-0.3.19-timing1-switch.zip`，证据 `evidence/TIMING1-VALIDATION.json`。沿用用户 FTP 更新和不备份约定，已替换 `/switch/OpenSaber/OpenSaber.nro` 并完整回读 SHA-256 校验，无新增旧包备份；传输记录在 ignored `build/timing1-device-update/`，新版真机时序和 SD 开销尚未验收。
- 2026-10-25 当前候选 `0.3.18-hud1`（源码已保存、已更新设备）：方块旁浮动得分使用 32px 字形、0.0035 pixel_size，实际大小约为原来的 2.8 倍；顶部命中/失误提示改为 44px、上方居中、显示 1.1 秒（新事件仍替换旧提示），避开中央来块区域。没有修改评分、节拍、碰撞或光剑距离。实际 PCK 的电视布局与字体两组回归 RESULT/failures 检查通过，OpenGL 命中/失误截图已人工核对；109 个脚本与 canonical compose 一致、完整中文字体哈希不变，沿用 engine-start1。包为 `build/OpenSaber-0.3.18-hud1-switch.zip`，证据 `evidence/HUD1-VALIDATION.json`。用户要求替换且不备份后，已通过 FTP 更新 `/switch/OpenSaber/OpenSaber.nro` 并完整回读 SHA-256 校验，本次未新增旧包备份，传输记录在 ignored `build/hud1-device-update/`；真机效果尚未验收。
- 2026-10-25 当前候选 `0.3.17-font1`（源码已保存、已更新设备）：字体文件及控件字号与 stage1 一致；歌名适配改为从真实字体数据创建新字体，清理上游空 FontFile 代理及重复回退，菜单/暂停与结算 TextMesh 使用独立原生字形缓存、共享只读字体数据。修正空代理后部分英文间距会变化。原版与新版桌面连续三次 V4 结算返回菜单均无字形漂移，未复现真机乱码，因此不能把源码风险当作已证实根因。当前 PCK 的 18 组本地回归 RESULT JSON/failures、51 项字体专项、21 项 OpenGL V4 返回菜单逐像素检查及严格模块审计均通过，109 个脚本与 canonical compose 一致，完整字体哈希不变；证据为 `evidence/FONT1-VALIDATION.json`。完整专项及限制见 `game/docs/SONG-TITLE-FONTS.md`，本地包 `build/OpenSaber-0.3.17-font1-switch.zip`，复用 engine-start1，无原生重编。 用户要求更新且不备份旧包后，已通过 FTP 替换 `/switch/OpenSaber/OpenSaber.nro` 并完整回读 SHA-256 校验；本次未新增旧包备份，传输记录在 ignored `build/font1-device-update/`。真机运行效果尚未验收。
- 2026-10-25 当前候选 `0.3.16-stage1`（源码已保存，已通过 FTP 更新）：V3 旋转事件盒按音频节拍、插值/停顿/方向/圈数/分布映射到现有 13 个方框；原有 type-8 旋转编排优先。固定舞台采用源灯组/主轴投影，不复刻官方环境几何或灯组拓扑，详见 `game/docs/STAGE-ROTATION.md`。每次切歌、重玩、回菜单清理唯一旋转 Tween、复位方框位置与朝向、恢复激光速度；连续 type-8 触发也先取消旧 Tween。已通过当前 PCK 的 17 组本地回归、36 项旋转专项和两份实际 V3 谱面回放；其中 Shut Up And Dance 的旋转数据与本次从设备读取的文件一致，109 个脚本与 canonical compose 一致、原始完整 CJK 字体及严格模块审计通过。复用同一 engine-start1 程序。已更新 `/switch/OpenSaber/OpenSaber.nro` 并回读 SHA 校验；旧版为 `/switch/OpenSaber/OpenSaber-before-stage1-20261025-190846.nro.bak`，本地备份和传输报告在 ignored `build/stage1-device-update/`。测试包 `build/OpenSaber-0.3.16-stage1-switch.zip`，证据 `evidence/STAGE1-VALIDATION.json`；尚未进行新版真机效果验收。
- 2026-10-25 新增本地候选 `0.3.15-v4`（源码已保存，已通过 FTP 更新设备）：canonical `game/adapter/beatmap_v4.gd` 与 compose 接入支持 V4 Info 4.0.0/4.0.1、V4/V4.1 索引谱面、独立基础灯光和 AudioData 分段采样时钟；原始歌曲文件不改写。墙两端、弧线两端和每个链节分别换算，保留同拍灯光顺序；不兼容时留在选歌界面说明原因并清空旧对象。旋转谱/动态 NJS 明确拒绝，事件盒与色彩增强仍未渲染，保留未编排通道的环境照明。实现边界与来源见 `game/docs/V4-SUPPORT.md`。已有两份公开 V4.1 实际谱面通过当前 PCK 的本地解析（原始 JSON 仅存 ignored `build/v4-research/`，不打包）。沿用 `engine-start1` 程序 SHA `c6b5f7e811865e6a8028eab94ac4718eb612533dcaa37a66b338885b9a9ae6ba`，本轮没有编译引擎；用户开启 FTP 并要求更新后，已替换 `/switch/OpenSaber/OpenSaber.nro` 并回读 SHA 校验一致。旧版保留为 `/switch/OpenSaber/OpenSaber-before-v4-20261025-175741.nro.bak`，本地备份及传输报告位于 ignored `build/v4-device-update/`。当前实际 PCK 的 15 组桌面回归及独立安装器组均通过（V4 专项 78 项、安装器 133 个样本/885 项），108 个打包脚本与 canonical compose 一致，完整 CJK 字体及严格模块审计通过。最终验证记录在 `evidence/V4-VALIDATION.json`，测试包为 `build/OpenSaber-0.3.15-v4-switch.zip`；真机效果未验收。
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
