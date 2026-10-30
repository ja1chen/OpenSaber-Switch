# 摄像头输入 / Camera input

## Mac 游玩入口

```sh
source tools/local-env.sh
bash tools/run_camera_macos.sh --refresh
```

启动本项目的桌面游戏及摄像头程序。默认由**摄像头提供双手位置和头部平移，左右 Joy-Con 的六轴提供各自的剑姿态**。先在 macOS 中自行连接 Joy-Con；程序只读取已连接设备，不配对或修改系统设置。菜单仍使用键盘或手柄。手柄是主输入：未检测到手、位置过期、相机未授权或位置 UDP 不可用时，继续使用手柄姿态和原有切击。摄像头只用合格的新样本更新剑柄位置；缺失时保留最后位置，从未识别时保留场景原始位置。只有对应手柄姿态本身无效才隐藏该剑并停用切击；不回退到视觉方向。

需要 macOS 13+、Swift 编译工具、CMake、固定的 Godot 编辑器及已初始化的游戏子模块。`tools/prepare_camera_sdl.sh` 从固定版本归档构建 SDL 3.4.18，校验 SHA-256；源码、库及缓存只保存在 `build/intermediate/current/camera-deps/`，不安装到系统。Swift 包直接使用这个固定路径的头文件和库，不依赖 `pkg-config`。可通过 `OPENSABER_SDL_ARCHIVE=/path/to/SDL-3.4.18.tar.gz` 提供同一归档。首次启动由系统请求摄像头权限。

`--refresh` 只替换生成的 `camera-project/`，保留原生工作区和最终 NRO。请先关闭旧游戏和摄像头窗口，脚本会拒绝覆盖运行中的程序。Swift 缓存位于当前中间目录的 `camera-swift/`；SDL 随 App 打包并携带许可。关闭摄像头窗口停止采集和此程序的手柄读取。

## 默认位置 + 六轴模式

- 默认采集预设为 **640 × 480**，不支持时使用设备的 medium 预设。输出使用跟随预设的非压缩格式；不能用空 `videoSettings` 字典，否则可能返回原生大尺寸。实际分辨率以日志的 `width` / `height` 为准。只运行身体腕点检测及独立脸部追踪，**不运行手指关键点或视觉剑向检测**。腕点是手部位置代理，不是手掌中心。红、蓝点表示左右腕点，白点表示平滑后的脸框中心；窗口没有原始图像和文字。
- 采用参考工程的自适应点滤波，直接发布最新位置，不启用视觉模式的 60–240 ms 显示缓冲，也不预测新位置。首次获取需至少三次观测、跨度至少 80 ms、置信度至少 0.45；已确认的近期轨迹可用 0.30 维持，但弱观测不更新剑柄位置，也不撤销手柄切击。单帧大跳变先拒绝，持续变化重新获取；双腕重叠歧义或多人场景撤销轨迹。
- 采集回调只记录时钟和转交图像。身体识别独占后台串行队列，最多一帧处理中、一帧待处理，新图像覆盖待处理旧图像；人脸使用另一个同样有界的队列，最高 12 FPS。默认模式在结果到达后立即到后台追踪队列滤波、编码及发送，合并尚未处理的结果，不等固定 60Hz 发布时钟。点位窗口和游戏显示上限仍为 60 FPS。
- 主线程只处理 AppKit 窗口绘制、权限及库要求的一次性生命周期操作。人脸结果不经主线程转交；身体识别、滤波、IMU 采样/积分、JSON 和 UDP 都在后台。Godot 场景对象仍在游戏物理帧应用最新输入，不从识别线程修改场景。
- SDL HIDAPI 分别读取第一代 Nintendo Joy-Con L/R（057e:2006/2007），不合并双手。沿用参考工程的传感器轴映射和姿态积分；后台轮询上限 120 Hz，只积分新的传感器时间戳。使用可在线程间调用的 `SDL_UpdateGamepads` / `SDL_PeepEvents`，不在后台调用要求主线程的 `SDL_PollEvent`。SDL 初始化和关闭依照其生命周期约束执行。相机尚未产生下一帧时，剑方向仍可更新。其他手柄没有据此完成兼容验证。
- L/ZL、R/ZR 分别立即归位；键盘 Q/E 也可归位。归位只使用当前新鲜传感器样本，不等静止。姿态无效时不捏造方向。X 保留既有归位方向选择，Y 保留既有模式键约定；此入口的位置来源始终是摄像头，不能把 Y 模式的虚拟手臂位移叠加成真实定位。Mac 的姿态适配独立于 Switch 原生输入，实体轴向和手感仍需设备验收。
- 有效 IMU 独立决定剑的姿态和可切击状态。摄像头样本的 `eligible` 在 v3 中只表示可更新位置，不能作为手柄控制开关。位置更新年龄上限 250 ms，点位窗口最长展示到观测后 350 ms；相机流超时或弱/缺失观测只停止位置更新。重新获取位置时应用新位置并重置该次不连续扫掠，防止跨屏瞬移切击；剑方向仍更新，随后正常切击。IMU 仍有 250 ms 样本年龄和 100 ms 流超时门控，手柄断连、归位和姿态失效仍清理扫掠历史。

这是单目二维位置映射加相对姿态，没有米制深度或绝对航向，不是完整六自由度定位，也不将虚拟位移记作真实挥臂距离。遮挡、全身构图、照明和摄像头内部处理仍影响腕点质量及延迟。

## 保留的视觉方向模式

```sh
OPENSABER_CAMERA_MODE=visual bash tools/run_camera_macos.sh --refresh
```

该显式选项保留参考 `GripFusionEngine`：优先 1280 × 720，同帧并行身体与手部检测，进行一对一身份关联、稳定握持锚点及方向门控，结合最高 80 ms 的有界预测与 60–240 ms 的自适应显示缓冲。游戏使用掌心位置和投影剑向；该模式不启动本项目的 SDL 手柄姿态发送器。低置信度、身份歧义、预测和过期数据不参与切击，命中年龄适配上限为 250 ms。

它便于比较保留的视觉算法，但缓冲和手部检测会增加开销。默认位置 + 六轴模式不经过这条方向推断或缓冲路径。

## 源码与参考范围

| 本项目位置 | 来源或职责 |
| --- | --- |
| `extensions/inputs/camera/tracking/Sources/SaberCore/` | 用户提供的 `camera-saber-demo` 握持融合、身份关联、显示时钟、IMU 姿态积分及相应数据类型。 |
| 同包的 `TrackingStability/`、`HeadTrackingCore/`、`HeadTrackingApple/` | 参考工程的自适应滤波、脸部目标选择和独立 Vision 队列。 |
| 同包的 `CameraTracking/` | 本项目的最新腕点模式，以及保留的视觉模式和协议适配。 |
| `apps/macos/camera/VisionObservation.swift` | 参考 Vision 观测提取，按模式决定是否运行手部请求。 |
| `apps/macos/camera/Controllers/` | 参考 SDL Joy-Con 设备层的独立适配；加入肩键归位、加速度输出及重复时间戳拒绝。 |
| `apps/macos/camera/main.swift`、`JoyConSender.swift` | 有限相机队列、点位窗口以及独立的相机/IMU UDP 发送。 |
| `extensions/inputs/camera/camera_input.gd`、`camera_motion_input.gd` | 本地协议、年龄/连续性检查与 IMU 相对姿态归位。 |
| `extensions/integrations/opensaber/runtime/original_bridge.gd` | 在实际游戏场景组合位置和姿态，并门控扫掠碰撞。 |

纳入的是独立维护的源码，构建或运行不读取另一个本地工程。没有引入录制材料、日志、SwiftUI 界面、iPhone 服务或远程连接。参考工程未提供独立许可证；不能将 SDL 或其他依赖的许可套用给这些源码。SDL 来源与许可见 [第三方声明](../THIRD_PARTY_NOTICES.md)。

## 验证与延迟诊断

可先执行 `bash tools/run_camera_macos.sh --refresh --build-only`，编译程序并生成桌面工程，不启动摄像头或手柄采集。启动脚本会保留运行中程序的覆盖保护。

回归必须使用独立生成工程，避免无界面测试占用用户的 `camera-project/`，导致刷新时提示关闭窗口。首次创建测试工程并导入资源：

```sh
source tools/local-env.sh
python3 tools/build.py compose --output build/intermediate/current/camera-tests-project
SDL_JOYSTICK_HIDAPI=0 SDL_JOYSTICK_IOKIT=0 SDL_JOYSTICK_MFI=0 \
  "$GODOT" --headless --path build/intermediate/current/camera-tests-project --editor --import
```

源码有变化时只重建这个独立测试工程；`compose` 要求输出目录不存在。准备好本地 SDL 后运行：

```sh
python3 tests/camera/run_tests.py --project build/intermediate/current/camera-tests-project
```

Swift XCTest 需要完整 Xcode；脚本仅为子进程选择已有 Xcode，不改变 `xcode-select` 或安装工具。测试使用合成观测、禁用物理输入的 SDL 虚拟设备和独立 UDP 测试端口。检查 Swift 用例数量与失败情况，以及每组 Godot `RESULT` 的非零检查数和空 `failures`。覆盖最新位置、缺失/弱观测时手柄继续控制、重捕获、旧视觉平滑、IMU 轴映射、重复时间戳、归位、断连、协议序列及实际游戏场景的组合输入；还检查主线程阻塞时后台手柄和人脸回调仍推进，以及身体队列只保留最新待处理帧。不能据此证明实体摄像头/手柄的性能或轴向已通过。

关闭旧窗口后启用本地诊断：

```sh
OPENSABER_CAMERA_DIAGNOSTICS=1 bash tools/run_camera_macos.sh --refresh
```

当前中间目录的 `camera-performance.log` 记录分辨率、处理 FPS、推理耗时、采集年龄、丢帧、观测缺失及摄像头输出资格；`camera-game-performance.log` 记录游戏帧率和最大帧间隔。默认模式的显示缓冲延迟为零，**不代表采集到游戏的延迟为零**。`visual_mode=0` 时不执行手指检测，`no_hands` 不用于判断默认模式质量；看 `no_left_wrist` / `no_right_wrist` 及输出资格。`callback_age_mean_ms` 是采集时间戳到回调的年龄，`inference_wait_mean_ms` 是回调到身体识别开始的等待，`inference_mean_ms` 是实际识别阶段，`publish_wait_mean_ms` 是识别完成到消费结果的等待。前面三个阶段共同组成采集到识别结束的年龄。日志不记录图像或点位坐标，仅本地保留。

采集到识别完成的年龄包括识别开始前的等待和识别本身。降低分辨率可能减少相机传输、读图和推理开销，但 Vision 的内部缩放、相机曝光/缓冲和显示刷新不会按像素数量等比例减少。相机约 30 FPS 时，低分辨率也不自动获得更高帧率。比较相同光照、构图和动作下的识别耗时、采集年龄与丢失率；显示缓冲和采集年龄有重叠，不能简单相加当作总延迟。实际端到端延迟仍需现场测量。

保留的 `CameraReplay` 可对本地参考格式记录回放视觉模式；只打印汇总和 `CAMERA_REPLAY_RESULT`。它不测量新相机的实时速度，原始记录不得复制到源码或提交。

## 协议与后续 Switch + iPhone

相机向 `127.0.0.1:26778` 发布 v3 `mode: position` 包：左右位置、真实观测年龄、资格和连续段，不包含方向；显式视觉模式仍使用 v2 位置/方向包。旧 v1 摄像头包不接受。Joy-Con 独立向 `127.0.0.1:26779` 发布 v1 IMU 包：每手四元数、加速度、数据年龄、代际、归位计数及失效事件。游戏默认 `-- --camera`，只有显式 `--camera-visual` 才消费视觉方向。

两路均检查数值范围、序号、会话、发送排队年龄和超时。重复发送不刷新摄像头观测年龄；手柄时间戳去重后才积分。协议只适用于同一 Mac 的时钟假设，没有认证，不可直接用于局域网。图像不保存或发送。后续 Switch + iPhone 仍需授权、设备发现、安全传输、时钟同步、深度质量及坐标校准，尚未实现。

## English

Run `source tools/local-env.sh`, then `bash tools/run_camera_macos.sh --refresh`. The default uses **camera wrist positions and head translation with independent Joy-Con six-axis blade orientation**. Connect the first-generation Nintendo Joy-Con L/R yourself in macOS first; this helper neither pairs devices nor changes system settings. Missing controller orientation disables that sword and its hits; camera direction is never used as a fallback. Missing/weak wrists, a stale or unavailable camera stream, and denied camera permission only stop position updates: IMU orientation and ordinary hits continue. Retain the last accepted position, or the original scene position before any detection. The text-free window shows red/blue wrist proxies and a white stabilized face-box centre, without camera imagery.

Requirements: macOS 13+, Swift tools, CMake, the pinned Godot editor and initialized game submodule. `tools/prepare_camera_sdl.sh` builds checksum-pinned SDL 3.4.18 into `build/intermediate/current/camera-deps/`, without system installation. Swift uses its known include/library directories directly, without requiring `pkg-config`. `OPENSABER_SDL_ARCHIVE` can supply the identical source archive. The app bundles its SDL library and license. Close both windows before `--refresh`; only the generated desktop game is replaced, preserving native workspaces and the final NRO. Swift caches remain under `camera-swift/`.

The default capture preset is **640 × 480**, with the device's medium preset as fallback. Uncompressed output follows the preset; an empty `videoSettings` dictionary would request native buffers instead. Verify actual `width` / `height` in diagnostics. It runs body-wrist detection and independent face tracking (up to 12 FPS), with no finger-landmark or visual blade-direction request. Adaptive point filtering publishes the latest measurement without a presentation buffer or position prediction. Initial acquisition requires three observations spanning 80 ms with confidence 0.45; recent confirmed tracks may continue at 0.30, but weak observations cannot update position and do not disable IMU-driven hits. Large isolated jumps are rejected; sustained changes reacquire. Overlapping wrist ambiguity and multiple bodies reset tracking. The capture callback only timestamps and hands off buffers. Separate body/face workers each keep one active input and at most one replaceable pending input. Default-mode results trigger background filtering, encoding and UDP immediately, without waiting for a 60 Hz publish timer. The point window/game still render at up to 60 FPS.

The SDL HIDAPI adapter keeps Joy-Con L/R separate, polls on a background queue at up to 120 Hz and integrates only new sensor timestamps. It uses thread-safe `SDL_UpdateGamepads` and `SDL_PeepEvents`; SDL initialization/teardown still respects its lifecycle constraints. Body/face inference, filtering, IMU integration and transport do not run on the AppKit main thread. Face results no longer detour through it. Godot applies snapshots in its physics frame. Blade orientation can update between camera frames. L/ZL or Q recentres the left hand; R/ZR or E recentres the right immediately from fresh IMU data, without a stillness gate. X retains direction selection; Y retains the existing mode key, while camera mode always obtains position from the camera. Physical axis mapping and feel still require hardware acceptance. Other controllers are not covered by this compatibility claim.

Fresh IMU independently enables blade orientation and hits. Camera v3 `eligible` means a position update is usable, not that controller input is enabled. Camera updates expire at 250 ms, and the dot display at 350 ms; a missing/weak/expired camera position leaves the handle where it was. Reacquisition resets the discontinuous sweep once to avoid teleport cuts, while preserving orientation. IMU still expires at 250 ms sample age or 100 ms stream silence. Controller disconnect/recenter invalidates sweep history. This remains 2D monocular position assistance plus relative attitude, without metric depth, absolute heading or measured arm travel.

`OPENSABER_CAMERA_MODE=visual bash tools/run_camera_macos.sh --refresh` explicitly preserves the prior palm/direction path: 720p preferred capture, parallel body/hand requests, identity association, grip stabilization, direction gates, bounded 80 ms prediction and a 60–240 ms adaptive presentation buffer. That mode does not start the SDL orientation sender. The default position/IMU path bypasses visual direction estimation and this buffer.

The supplied reference contributes tracking, adaptive filtering, face tracking, IMU estimation and the adapted SDL device layer. Local code combines their outputs in the actual game. No recordings, logs, external local-project dependency, iPhone service or remote connection are included. The supplied reference has no standalone license; SDL's zlib license does not apply to that reference code. See [third-party notices](../THIRD_PARTY_NOTICES.md).

`bash tools/run_camera_macos.sh --refresh --build-only` compiles and imports without launching capture. For regression, compose and import the separate `camera-tests-project/` shown above so tests do not block the user’s desktop refresh. After preparing SDL, run `python3 tests/camera/run_tests.py --project build/intermediate/current/camera-tests-project`. Tests use synthetic observations, virtual SDL devices with physical input disabled, and isolated UDP ports. Tests also block the main run loop while expecting background head/controller delivery, check bounded latest-frame replacement, and verify that camera loss leaves controller gameplay active. The runner checks Swift counts/failures and all Godot RESULT counts/failures. These checks cannot establish camera latency or physical controller correctness.

`OPENSABER_CAMERA_DIAGNOSTICS=1 bash tools/run_camera_macos.sh --refresh` writes local aggregate camera and game logs under the current intermediate directory. Capture-to-inference age includes waiting before inference. Diagnostics separate capture-to-callback age (`callback_age_mean_ms`), inference queue wait (`inference_wait_mean_ms`), inference duration and result-publication wait (`publish_wait_mean_ms`). Lower resolution may reduce transfer and processing costs, but internal model resizing, camera buffering/exposure and display refresh prevent proportional speedups. It does not automatically raise a 30 FPS camera's frame rate. Compare inference time, capture age and missing observations under the same conditions; capture age and presentation delay overlap and must not simply be added. Zero presentation buffer does not mean zero end-to-end delay. No new real-camera performance is implied by synthetic tests.

Local camera UDP uses port 26778: v3 position packets omit direction; explicit visual mode uses v2. Independent IMU v1 packets use port 26779 and carry per-hand attitude, acceleration, age, continuity and recenter state. Both receivers reject invalid, reordered or stale packets. The same-host, unauthenticated protocol sends no images and is not suitable for LAN use. Switch + iPhone still requires secure discovery/transport, clock synchronization, coordinate/depth contracts and calibration.
