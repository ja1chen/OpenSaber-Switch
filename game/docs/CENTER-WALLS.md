# 隐藏中间障碍墙

候选版本：`0.3.27-walls1`，基于 `main bba8767`。

设置页在 **Bombs Enabled** 正下方增加 **Hide Center Walls**，默认开启。
新安装以及没有该配置键的旧配置均使用开启状态。Apply 保存，B 取消未保存修改；
关闭后恢复原谱面的全部障碍墙，Default 恢复开启。

四条轨道的编号为 0、1、2、3。墙的横向范围与中间两条轨道 `[1,3)` 有重叠时，
在游玩生成节点之前跳过整面墙，包括横跨多条轨道的宽墙和需要下蹲的上方墙。
完全位于左右外侧的墙保留，不剪裁或改变其尺寸、材质、时序及碰撞。
被跳过的墙不会生成 Mesh、Area 或 CollisionShape，因此没有不可见墙的碰撞/反馈。

V2 与 V3 解析、V4 索引转换后都经过同一生成入口。谱面原始障碍数据仍保留，
重玩、重新载入及设置关闭时不受之前过滤影响。音符、炸弹、舞台背景不使用此过滤。
配置键为 `OpenSaber/hide_center_walls`，沿用现有 `user://config.ini`，不读取或迁移用户账号资料。

实现只在 `game/tools/compose.py` 生成补丁，固定 upstream 不变。复用 motion2 原生程序，
无需重编 Godot、启动 Container 或清除着色器缓存。
验证入口为 `game/tests/controls038/center_walls.gd`，包含真实 Map → Playing → Wall 生成、
V2/V3/V4、两侧边界、宽墙/上方墙、开关恢复、保存/取消/默认及设置焦点和布局。
最终验证记录见 `evidence/WALLS1-VALIDATION.json`；桌面结果不代表 Switch 真机画面验收。
