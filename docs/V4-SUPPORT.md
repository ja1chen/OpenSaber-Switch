# V4 谱面支持

源码适配器 `extensions/core/godot/beatmap_v4.gd` 在内存中转换元数据和玩法数据，下载的文件保持字节不变。`compose.py` 将其接入固定的 Map、MapInfo 和 DifficultyInfo 类，无须修改上游、合并分支、修改原生引擎或增加模块。

## 支持范围

- Info.dat 4.0.0 / 4.0.1：标题、作者、主歌曲音频（与独立预览区分）、封面、预览时序、难度标签和等级及 NJS 字段。
- Standard、OneSaber、NoArrows 和 Lawless 难度；跳过不可游玩及旋转玩法，混合歌曲保留支持的条目。
- 无动态 NJS 的 Gameplay 4.0.0 和 4.1.0：索引彩色音符、炸弹、墙、弧线和连锁；正确解码省略的零索引，使用前检查索引，加载失败时清空先前物体和事件栈。
- AudioData 4.0.0：连续有序的 `bpmData` 采样和节拍区间。通过二分查找映射到现有固定速率运行时时钟；墙和弧线映射两端，每个连锁切片独立映射，灯光使用相同变换。不修改源 BPM 或字典；没有音频数据引用时使用 Info 中声明的固定 BPM。
- V4 元数据引用 V2/V3 玩法时使用玩法内置灯光和 V4 AudioData 时钟；其他 V2/V3 歌曲沿用现有路径。
- 独立 Lightshow 4.0.0 的 `basicEvents` 和 `basicEventsData` 接入原有五个灯光通道及环、激光事件驱动，保留同时间事件顺序。
- 安装器在原子提交前验证 AudioData、灯光和预览引用，以及有界 JSON、索引、变速区间和必需模组。

## 限制

- 不支持事件盒组、颜色增强、官方场景复现、官方配色、LUFS 自动化、动态 NJS 和旋转轨道。事件盒和颜色增强会记录警告；未分配的灯光通道保持舞台环境光。动态 NJS 和非零旋转轨道会明确报错，避免静默错放物体；必需模组会被拒绝。
- 变速时保持到达时间，仍使用原游戏固定的提前量和移动模型，不复现官方跳跃轨迹，也不改变 Switch 原有评分和输入行为。
- 这些是桌面、源码及打包层面的保证，仍需 Switch 实机验证。

## 参考资料

- [BSMG 谱面格式规范](https://bsmg.wiki/mapping/map-format/)
- [OpenSaberPlus 索引转换思路](https://github.com/arpruss/OpenSaberPlus/tree/godot-4-port/game)（MIT）；未沿用其中已知的 [bmp 拼写错误](https://github.com/arpruss/OpenSaberPlus/pull/5)。

OpenSaberPlus 主代码采用 MIT 许可，版权属于 Holger Dammertz 和 Alexander Pruss（2020–25）。所参考方法的完整许可见 `content/licenses/OpenSaberPlus-MIT.txt`。
