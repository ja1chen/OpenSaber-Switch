import SwiftUI
import Combine
import AVFoundation
import CameraTracking
import UIKit

private final class BroadcasterRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var broadcaster: PhoneBroadcaster?
    func set(_ value: PhoneBroadcaster?) { lock.lock(); broadcaster = value; lock.unlock() }
    func offer(_ packet: CameraPacket) {
        lock.lock(); let current = broadcaster; lock.unlock()
        if current?.session.uuidString == packet.session { current?.offer(packet) }
    }
}

@MainActor
final class SaberCamModel: ObservableObject {
    enum State { case idle, starting, waiting, connected }
    @Published var state: State = .idle {
        didSet { UIApplication.shared.isIdleTimerDisabled = state != .idle }
    }
    @Published var message = ""
    @Published var preview: CameraPacket?
    @Published var previewAspect = 3.0/4.0
    @Published var showsRawVideo = false
    @Published var showsTrackingPoints = false {
        didSet { capture.setPreviewPointsEnabled(showsTrackingPoints) }
    }
    @Published var previewOverlay: CameraPreviewOverlay?
    @Published var previewRotation = 90.0
    private let capture = PhoneCapture()
    private let relay = BroadcasterRelay()
    private var broadcaster: PhoneBroadcaster?
    private var run: UUID?
    private var resumeSharing = false
    var cameraSession: AVCaptureSession { capture.previewSession }
    init() {
        let relay = self.relay
        capture.onPacket = { packet in relay.offer(packet) }
        capture.onFailure = { [weak self] id, message in
            DispatchQueue.main.async { guard let self, self.run == id else { return }; self.stop(message:message) }
        }
    }
    func start() {
        guard state == .idle else { return }
        let id = UUID(); run = id; state = .starting; message = ""
        AVCaptureDevice.requestAccess(for:.video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.run == id else { return }
                guard allowed else { self.stop(message:"无法使用摄像头，请在系统设置中允许访问。 "); return }
                let broadcaster = PhoneBroadcaster(session:id)
                broadcaster.onState = { [weak self] state in
                    DispatchQueue.main.async {
                        guard let self, self.run == id else { return }
                        switch state {
                        case .starting: self.state = .starting
                        case .waiting: self.state = .waiting
                        case .connected: self.state = .connected
                        }
                    }
                }
                broadcaster.onNotice = { [weak self] text in
                    DispatchQueue.main.async { guard let self, self.run == id else { return }; self.message = text }
                }
                self.broadcaster = broadcaster; self.relay.set(broadcaster)
                self.capture.start(id:id); broadcaster.start()
            }
        }
    }
    func stop(message: String = "") {
        resumeSharing = false
        run = nil; relay.set(nil); capture.stop(); broadcaster?.stop(); broadcaster = nil
        state = .idle; preview = nil; previewOverlay = nil; self.message = message
    }
    func suspend() {
        let wasSharing = state != .idle
        stop()
        resumeSharing = wasSharing
    }
    func resume() {
        let requested = resumeSharing
        resumeSharing = false
        if requested { start() }
    }
    func refreshPreview() {
        let result = capture.snapshot(); preview = result?.0
        if let aspect = result?.1 { previewAspect = aspect }
        let details = capture.previewDetails()
        previewOverlay = showsTrackingPoints ? details.overlay : nil
        if previewRotation != details.rotation { previewRotation = details.rotation }
    }
}

@main
struct SaberCamApp: App {
    @StateObject private var model = SaberCamModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            SaberCamView(model:model)
                .preferredColorScheme(.dark)
                .onChange(of:scenePhase) { _, phase in
                    if phase == .background { model.suspend() }
                    else if phase == .active { model.resume() }
                }
        }
    }
}

private struct SaberCamView: View {
    @ObservedObject var model: SaberCamModel
    private let timer = Timer.publish(every:1.0/60,on:.main,in:.common).autoconnect()
    private let accent = Color(red:0.35,green:0.87,blue:0.82)
    private var status: String {
        switch model.state {
        case .idle: return "未共享"
        case .starting: return "准备中"
        case .waiting: return "等待 Switch"
        case .connected: return "已连接"
        }
    }
    private var statusColor: Color {
        switch model.state {
        case .idle: return Color(red:130.0/255,green:146.0/255,blue:165.0/255)
        case .starting, .waiting: return Color(red:1,green:100.0/255,blue:107.0/255)
        case .connected: return Color(red:85.0/255,green:217.0/255,blue:139.0/255)
        }
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    HStack(spacing:12) {
                        Image(systemName:"viewfinder").font(.system(size:23,weight:.semibold)).foregroundStyle(accent)
                        Text("Saber Cam").font(.system(size:29,weight:.bold,design:.rounded))
                        Spacer()
                        Circle().fill(statusColor).frame(width:8,height:8)
                            .accessibilityHidden(true)
                        Text(status).font(.subheadline).foregroundStyle(.secondary)
                    }
                    CameraPreview(session:model.cameraSession, packet:model.preview, aspect:model.previewAspect,
                                  overlay:model.previewOverlay, rotation:model.previewRotation,
                                  showsVideo:model.showsRawVideo && model.state != .idle)
                        .frame(height:min(geometry.size.height*0.50,420))
                        .accessibilityLabel("手和头的位置预览")
                    Button {
                        if model.state == .idle { model.start() } else { model.stop() }
                    } label: {
                        Text(model.state == .idle ? "开始共享" : "停止共享")
                            .font(.headline).frame(maxWidth:.infinity).frame(height:52)
                    }
                    .buttonStyle(.plain).foregroundStyle(Color(red:0.03,green:0.15,blue:0.14))
                    .background(accent).clipShape(RoundedRectangle(cornerRadius:14))
                    .accessibilityIdentifier("sharingButton")
                    CameraPreviewControls(showsVideo:$model.showsRawVideo, showsPoints:$model.showsTrackingPoints)
                    if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(.secondary) }
                    Spacer(minLength:0)
                }
                .padding(.horizontal,24).padding(.top,20).padding(.bottom,28)
                .frame(maxWidth:600,minHeight:geometry.size.height,alignment:.top)
                .frame(maxWidth:.infinity)
            }
            .background(Color(red:0.025,green:0.04,blue:0.06).ignoresSafeArea())
        }
        .onReceive(timer) { _ in model.refreshPreview() }
    }
}

#Preview("Saber Cam") { SaberCamView(model:SaberCamModel()).preferredColorScheme(.dark) }
