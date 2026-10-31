# 摄像头输入

## Switch 与 iPhone：Saber Cam

Saber Cam 是独立的 iPhone 辅助程序；Switch 仍使用 Joy-Con 六轴控制剑的方向和切击。手机只提供二维腕点和脸框中心，不提供真实三维位置、深度或绝对朝向，也不把虚拟位移算作真实挥臂距离。

1. Switch 和 iPhone 连接同一可信 Wi-Fi。在 iPhone 的 Saber Cam 按 **开始共享**，按系统提示允许相机和本地网络；竖直固定手机，让玩家头部和双腕入镜。预览只画红、蓝腕点和白色脸框中心，不显示或发送相机图像。
2. 在 Switch 的 **Songs** 页面按 **+**，切换右上角的 **Saber Cam**。圆点为灰色表示关闭，红色表示未连接，绿色表示已连接；iPhone 使用相同的状态颜色。启用后自动发现并连接手机，不需要输入地址、配对码或逐次确认。再次按 + 关闭。连接期间位置来自固定初始位置与摄像头点位，手柄只提供方向；暂时看不到手时保留上次位置并继续手柄控制。断开或等待连接时自动恢复 Dynamic 虚拟手臂。
3. 连接成功后正常选歌游玩。有效的手机腕点更新剑柄的二维位置；头点更新视角位置。游戏中按 X 以当前头点为参考回中位置，头点和双手应用同一平移；手机已连接时，L/R 只回中手柄角度，不因角度归位重置位置。连接中暂时缺帧或识别不到手时保留最近有效腕点，手柄姿态和切击继续工作；断线后立即恢复 Dynamic 虚拟手臂，L/R 沿用原有归位行为。重新获得位置时先清除不连续的扫掠，避免瞬移切击。

首次配置时，将 [`Local.xcconfig.example`](../apps/ios/SaberCam/Config/Local.xcconfig.example) 复制为同目录的 `Local.xcconfig`，填入自己的 `APP_BUNDLE_ID` 和 `APP_TEAM_ID`。本地文件由 Git 忽略；默认配置使用 `com.opensaber.SaberCamera` 和空 Team，真机签名时需填写自己的有效 Bundle ID 和 Team ID。之后在 Xcode 中打开 [`SaberCam.xcodeproj`](../apps/ios/SaberCam/SaberCam.xcodeproj)，选择 **SaberCam** scheme 和真机即可自行运行；Apple 账号及签名仍须在 Xcode 中可用，不要在 target 的 Build Settings 中重新写死这两个值。仓库不包含证书或账号。

命令行或 CI 可用 `APP_BUNDLE_ID`、`APP_TEAM_ID` 环境变量，通过 `bash tools/build_saber_cam.sh` 传给 `xcodebuild`；脚本同时接受普通 `xcodebuild` 参数。例如只验证无签名真机编译：

```sh
APP_BUNDLE_ID=com.example.SaberCam APP_TEAM_ID=YOUR_TEAM_ID \
  bash tools/build_saber_cam.sh -configuration Debug -sdk iphoneos \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

显式 `xcodebuild` 构建参数优先于非空环境变量，随后依次是本地配置和仓库默认值。`SABER_CAM_DERIVED_DATA` 可覆盖脚本的本地中间产物目录。终端环境变量不会自动配置从 Dock 打开的 Xcode；Scheme 的运行环境变量也不是构建签名设置。

模拟器用于构建与界面检查，不能证明摄像头识别、局域网或 Switch 真机体验。进入后台会停止相机和共享；返回后重新按 **开始共享**，Switch 会继续自动搜索并重连。系统会持续给出相机相对重力的角度；本项目按最近的 90 度方向识别，轻微安装倾斜不会阻止采集。转动跨越方向象限后需固定并重新连接。[Apple：RotationCoordinator](https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator)

手机开启共享后通过 Bonjour 发布 `_sabercam._tcp` 服务并接受一台 Switch 的连接；Switch 仅在用户开启功能后发现局域网服务并作为客户端连接。发现和传输不使用密码、认证或加密，与参考演示的直连授权方式一致，因此应只在可信 Wi-Fi 上使用；同一网络有多部手机共享时可能连接其中任意一台。关闭手机共享即可断开，Switch 会继续寻找可用手机。当前 Switch 发现使用私有 IPv4；手机不请求麦克风或照片库，也不录制视频。应用不主动记录网络地址或原始观测。

Switch 使用临时 UDP 端口查询 Bonjour 服务，并解析 PTR、SRV 和 IPv4 地址；手机的 TCP 服务默认使用端口 `45810`。查询采用 [RFC 6762](https://www.rfc-editor.org/rfc/rfc6762.html#section-6.7) 的单次查询和单播应答方式，服务记录按 [RFC 6763](https://www.rfc-editor.org/rfc/rfc6763.html#section-12.1) 解析。

连接时以握手往返时间估算手机与 Switch 的**单调时钟**偏差，并定期重新校准；不依赖两台设备的日期或时区。Switch 当前原生引擎的 Unix 时间接口返回零，因此不能直接用 Mac 同机协议的墙钟判断网络年龄。无序、过期或格式无效的帧不更新位置；这些检查不能代替真实 Wi-Fi 抖动与端到端延迟测量。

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
- L/ZL、R/ZR 分别立即归位；键盘 Q/E 也可归位。归位只使用当前新鲜传感器样本，不等静止。姿态无效时不捏造方向。X 回中游戏位置；游戏中不再使用 Y 选择位置模式。此入口的位置来源始终是摄像头，不叠加虚拟手臂位移。Mac 的姿态适配独立于 Switch 原生输入，实体轴向和手感仍需设备验收。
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
| 同包的 `CameraTracking/` | 本项目的最新腕点模式、Vision 观测提取、保留的视觉模式以及 Saber Cam 局域网共享协议。 |
| `apps/ios/SaberCam/` | iPhone 相机采集、精简连接界面和三点预览。 |
| `apps/macos/camera/Controllers/` | 参考 SDL Joy-Con 设备层的独立适配；加入肩键归位、加速度输出及重复时间戳拒绝。 |
| `apps/macos/camera/main.swift`、`JoyConSender.swift` | 有限相机队列、点位窗口以及独立的相机/IMU UDP 发送。 |
| `extensions/inputs/camera/camera_input.gd`、`camera_motion_input.gd`、`saber_cam_discovery.gd`、`saber_cam_receiver.gd` | 位置校验、Mac IMU 归位及 Switch 的显式局域网接收。 |
| `extensions/integrations/opensaber/runtime/original_bridge.gd` | 在实际游戏场景组合位置和姿态，并门控扫掠碰撞。 |

纳入的是独立维护的源码，构建或运行不读取另一个本地工程。没有引入参考工程的录制材料、日志、原始视频预览或调试界面。Saber Cam 的精简界面和局域网连接由本项目实现。参考工程未提供独立许可证；不能将 SDL 或其他依赖的许可套用给这些源码。SDL 来源与许可见 [第三方声明](../THIRD_PARTY_NOTICES.md)。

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

Swift XCTest 需要完整 Xcode；脚本仅为子进程选择已有 Xcode，不改变 `xcode-select` 或安装工具。测试使用合成观测、禁用物理输入的 SDL 虚拟设备和独立 UDP 测试端口。检查 Swift 用例数量与失败情况，以及每组 Godot `RESULT` 的非零检查数和空 `failures`。覆盖最新位置、缺失/弱观测时手柄继续控制、重捕获、旧视觉平滑、IMU 轴映射、重复时间戳、归位、断连、协议序列及实际游戏场景的组合输入；还检查主线程阻塞时后台手柄和人脸回调仍推进、身体队列只保留最新待处理帧，以及 Swift 手机服务端和 Godot 接收器在隔离回环地址上的自动发现、时钟同步、位置传输及断线重连；完整重连链路的发现应答由本地夹具提供；另在 macOS 回环接口用系统 Bonjour 响应测试发现解析。这些均不是设备实测。不能据此证明实体摄像头/手柄的性能或轴向已通过。

关闭旧窗口后启用本地诊断：

```sh
OPENSABER_CAMERA_DIAGNOSTICS=1 bash tools/run_camera_macos.sh --refresh
```

当前中间目录的 `camera-performance.log` 记录分辨率、处理 FPS、推理耗时、采集年龄、丢帧、观测缺失及摄像头输出资格；`camera-game-performance.log` 记录游戏帧率和最大帧间隔。默认模式的显示缓冲延迟为零，**不代表采集到游戏的延迟为零**。`visual_mode=0` 时不执行手指检测，`no_hands` 不用于判断默认模式质量；看 `no_left_wrist` / `no_right_wrist` 及输出资格。`callback_age_mean_ms` 是采集时间戳到回调的年龄，`inference_wait_mean_ms` 是回调到身体识别开始的等待，`inference_mean_ms` 是实际识别阶段，`publish_wait_mean_ms` 是识别完成到消费结果的等待。前面三个阶段共同组成采集到识别结束的年龄。日志不记录图像或点位坐标，仅本地保留。

采集到识别完成的年龄包括识别开始前的等待和识别本身。降低分辨率可能减少相机传输、读图和推理开销，但 Vision 的内部缩放、相机曝光/缓冲和显示刷新不会按像素数量等比例减少。相机约 30 FPS 时，低分辨率也不自动获得更高帧率。比较相同光照、构图和动作下的识别耗时、采集年龄与丢失率；显示缓冲和采集年龄有重叠，不能简单相加当作总延迟。实际端到端延迟仍需现场测量。

保留的 `CameraReplay` 可对本地参考格式记录回放视觉模式；只打印汇总和 `CAMERA_REPLAY_RESULT`。它不测量新相机的实时速度，原始记录不得复制到源码或提交。

## Mac 本地协议

Mac 相机向 `127.0.0.1:26778` 发布 v3 `mode: position` 包：左右位置、真实观测年龄、位置更新资格和连续段，不包含方向；显式视觉模式仍使用 v2 位置/方向包。旧 v1 摄像头包不接受。Joy-Con 独立向 `127.0.0.1:26779` 发布 v1 IMU 包：每手四元数、加速度、数据年龄、代际、归位计数及失效事件。游戏默认 `-- --camera`，只有显式 `--camera-visual` 才消费视觉方向。

Mac 协议仅用于同一台机器，没有局域网认证；不要直接向外网开放。Switch 使用上文独立的显式局域网连接，并通过会话、格式和时钟检查接收手机的 v3 位置样本。两种路径都不保存或发送相机图像。
