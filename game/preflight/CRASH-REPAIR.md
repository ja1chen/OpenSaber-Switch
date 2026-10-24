# Open Saber Switch 0.3.0 启动崩溃与 0.3.1 修复记录

## 已证实的原因

用户提供的本次 Godot 输出与相同 Build ID 的系统崩溃报告，能够与实际交付的 0.3.0 ELF 对齐。不是只依据“看到启动图”猜测阶段。

- 0.3.0 NRO SHA-256：2bc9d8bd98e023b51ed0ba848e07b7caaf66eab673ea1d13cc25b330f32df3e8。
- 0.3.0 ELF SHA-256：4885f7ad663b7bf6ed0b2fbd3af98644ecae85b2d7a507a03028f47b20f00772。
- Build ID：0e13973cf01a8eafee83a84328a7370db4b7fe11。
- 原生阶段已通过 RomFS、图形与音频初始化，进入 MAIN_START_BEGIN 后未返回。
- Godot 输出明确报告无法取得 FastNoiseLite 类，Arc.material 因资源类型不可识别而加载失败。
- 实际 NX 构建关闭了 noise 模块。原 Arc.gd 静态初始化对失败的 load() 结果直接调用 duplicate()。
- 崩溃为零地址 DataAbort；模块内 PC 0x1457d98 由交付 ELF 的函数符号定位到 Resource::duplicate(bool) const，故障指令解引用零值寄存器。

因果链：原生模块遗漏 → 原材质加载失败 → 静态初始化使用空资源 → 本次系统关闭。ELF 保留函数符号，但未包含源码行级 DWARF；没有声称反解出了精确 C++ 行号。

日志显示为完整 Application 模式。没有证据把本次关闭归因于相册模式、内存不足或着色器编译。

## 修复内容

1. 开启原来被关闭的 noise 模块，保留 FastNoiseLite、NoiseTexture2D 及原 Arc、墙体、背景材质。新旧原生模块开关仅 noise 一项变化，原 CSG 模块仍开启。
2. 原 Arc 的四个静态材质初始化经小范围适配，先检查所需原生类与材质非空，再复制。缺资源时记录明确错误并返回标记占位材质，避免再次对空对象调用 duplicate()。正常发行版不允许依赖占位材质通过检查。
3. 审计真正待打包的 PCK，而不是只扫描源工程：校验每项 MD5，解析二进制资源及压缩资源，匹配原生类、生成的模块注册代码、有效模块宏与冻结的 SCons 配置。未知类型、缺依赖或关闭模块使打包失败。
4. 严格检查也覆盖孤立资源。未使用的 OpenXR action-map 与上游 HighscoreTableTest 开发测试场景/脚本不进入运行包。原旧材质的重命名前贴图路径由同一原图的兼容路径补齐，没有替换活跃场景、删除效果或另写简化舞台。
5. 包装器重新运行严格审计，再检查 PCK SHA-256，拒绝过期报告与变动后的文件；原生 ELF、构建配置及注册文件按冻结清单验证。
6. 同模块裁剪主机实际运行又发现一处仅靠类依赖审计看不到的 API 差异：rendering_device=no 时，RenderingServer 不注册 get_rendering_device()，原 event_driver.gd 的静态调用会令依赖脚本编译失败。适配改为 has_method 检查后动态调用；不存在时沿用原作 OpenGL 的同一背景对比度/强度分支，不删灯光或背景效果。这是发布前新增门禁发现的后续问题，不与用户日志已定位的首次空地址崩溃混为一谈。

## 修复构建身份

- 固定 NX 上游：Decryptu/godot 1467fbb330a5085e09f7abdbe308d6dd0e117957。
- 修复 ELF SHA-256：9d06ea0ffa929a711742c1f820ab56f5b3cb77d34b9a7c5564d7c270506bf7a1。
- 修复 Build ID：ab40be52fb68df1af3f3eda47419da1dfa5fdcc5。
- 最终 NRO SHA-256：b8ef6064ed416c4c46675eff617d6054dbe95c782d0f7a0a5c27c93d1de2355c。
- 最终 PCK SHA-256：a9504a5de42c4903c9a766edbcba6bb5e255bfdb6a523ee59186dda802f498c7。
- 原作场景及玩法来源：leandrodreamer/BeepSaber 64200ad3572b634ae57159e234e87b5e3e5d96eb。
- 后端仍为固定官方工具链中的 stock Mesa，未加入独立的程序二进制缓存实验。

## 验证边界

此前完整桌面 Godot 的通过不能证明裁剪后的 NX 引擎具备所需类，这一验收缺口已经确认。修复版增加真实构建配置/PCK 门禁，并构建同版本、同有效模块的无显示主机模板，做 noise-off 与 noise-on 的实际资源加载对照。

最终冻结 PCK 已通过严格闭合检查及裁剪主机309项实际加载/脚本/主场景断言；旧 noise-off 基线按预期失败。相同裁剪模板继续通过28项谱面/PCM/背景分支、223项操作、9项特殊物件、13项空资源保护与六整谱395块自然流程。全部失败数组为空。输入为合成输入，渲染/音频为无显示 Dummy。详细结果见 TEST-RESULTS.json。强制 --quit-after 终止偶发预览 WAV 引用清理警告，正常有序退出探针无此错误；原字体 UID 会回退到已打包有效路径。均保留原日志，不隐藏。

这些措施验证已定位的模块遗漏及空资源路径，不等同 Switch GPU、Joy-Con、音频、性能或实际启动验证。新包仍需真机结果确认是否存在后续问题；尚无可安装 NSP。本次没有读取密钥、账号或操作用户设备。

## 日志位置

SD 卡 /switch/godot_nx_launch.log 和 /switch/godot_nx.log。若再次系统关闭，匹配时间的 atmosphere/crash_reports 报告有助于按新 Build ID 定位。日志可能被下一次运行覆盖，不需为了收集而重复启动。正常退出后的音频统计与启动失败日志应分别解释。
