# 六轴历史采样与运行性能观测

历史采样降低渲染帧率对姿态积分的影响；显示仍按渲染帧更新，不能据此推断端到端延迟。

## 历史样本链路

- 固定 libnx 4.12.0 的 `HidNpadSixAxisSensorLifo` 有 17 个槽；`hidGetSixAxisSensorStates` 返回最新在前。
  原来请求一条，现在请求最多 17 条。协议依据为 [libnx hid.c](https://github.com/switchbrew/libnx/blob/v4.12.0/nx/source/services/hid.c) 和 [hid.h](https://github.com/switchbrew/libnx/blob/v4.12.0/nx/include/switch/services/hid.h)。
- `nx_motion_core.h` 在有界数组内按序号排序，独立维护每只手的读取游标。已见记录不重新消费，
  无效记录也推进读取游标，避免下一轮重复读到旧坏样本而不断重置。
- 首次/重新连接仍要求计数前进。断连、无效信号和计数回退保留原代际与有效性规则。
  只发布同一有效代际中的新样本，最多 17 条；最新单样本字段保留，`api_version` 仍为 1。
- 新增 `history_version=1`、序号/原生间隔/角度/角速度/方向的 packed arrays；不用逐样本嵌套 Dictionary。
  旧脚本可以忽略这些扩展；新脚本在旧引擎上保留原单样本路径，但最终候选必须使用新的完整 NRO。
- `gyro_pose_tracker.gd` 对每个相邻样本的累计角度差分别构造旋转，并按时间顺序相乘。
  不再把整帧跨越的多次转动合成一次旋转。原有小角度修正也改为逐样本执行。
- 小角修正将原生 `delta_time` 按纳秒解释；这是保留原生字段及
  角速度单位假设的实现，不是新增物理校准。角度差/角速度一致性与小角度门限会拒绝不相符的修正。
  主积分来自实际累计角度差，不使用主线程帧间隔推算挥动。
- 数据形状、序号顺序、矩阵和数值须通过验证。缺失历史、异常角度跳变会用当前 Native 姿态在
  **同一个零位**下重新建立积分参考，并增加 tracker 代际，切断碰撞扫掠；不会补造缺失挥动。
  这类恢复可能产生可见姿态变化，不能保证 Native 本身没有漂移；日志会统计 `history_resyncs`。
- L/R 即时归位仍以最新姿态为零位，归位前的整批历史不再执行。左右手状态独立。
  同一帧内重复物理更新不会重新积分或凭空开启新的挥击门限。

## 常态记录

`motion_diagnostics.gd` 默认关闭。在构造详细手部字典和序列化之前退出；普通运行不产生新高容量六轴文件。
既有文件保留，不自动删除。专项调用 `start_detailed_motion_capture(duration_ms)` 才开启，默认 60 秒、最长 120 秒；
到期停止新增样本/事件，已缓冲内容仍只在非游玩边界保存。旧 4 MiB/2600 行上限继续有效。

每秒性能摘要写入既有后台 `timing-{latest,previous}.jsonl`，每份最多 256 KiB，待写队列最多 64 KiB。
使用白名单数字，不包含原始六轴轨迹、歌曲路径、名称或账号。记录 `kind=performance`：

| 字段 | 含义 |
|---|---|
| `frame_mean_ms`, `frame_max_ms` | 当前窗口帧均值和最大值 |
| `frame_p50_upper_ms`, `frame_p95_upper_ms`, `frame_p99_upper_ms` | 固定 128 桶直方图给出的上界；常规分辨率 1 ms，溢出桶用窗口最大值 |
| `motion.polls/total_us/max_us` | 脚本输入处理次数及耗时 |
| `motion.reused_physics_callbacks` | 同帧重复物理回调数，不等于传感器丢包 |
| `motion.hands` | 每手处理样本、历史重建次数、原生收取/重复/缺失/无效计数及代际、零位版本 |
| `native_phases` | 原生读取、主循环、物理、普通脚本阶段、渲染同步、绘制调用、swap 调用及读取结束到 swap 入口的 CPU 墙钟耗时 |
| `native_interval_complete` | 首次或切换游戏阶段后先取基线；该标记为 false 的窗口不用于原生耗时对比 |
| `physics_hz`, `fps_limit`, `vsync_mode` | 运行时实际设置，避免把旧版项目配置键当成有效设置 |

原生阶段互相嵌套，不能简单相加；`render_draw` 可能包含 `swap`。
`max_us_cumulative` 明确为进程累计最大值，其余 count/total/mean 为两次快照差值。
这些 CPU 时长不等于 GPU 执行时间、蓝牙传输时间或显示器实际呈现时间。
阶段切换丢弃混合帧；菜单和游玩统计不混用。
