import SwiftUI
import UIKit
import AVFoundation
import CameraTracking

struct CameraPreviewControls: View {
    @Binding var showsVideo: Bool
    @Binding var showsPoints: Bool
    var body: some View {
        HStack(spacing:12) {
            Toggle(isOn:$showsVideo) {
                Label("原始画面", systemImage:"video").frame(maxWidth:.infinity, minHeight:32)
            }
            .accessibilityIdentifier("rawPreviewButton")
            Toggle(isOn:$showsPoints) {
                Label("跟踪点", systemImage:"point.3.connected.trianglepath.dotted").frame(maxWidth:.infinity, minHeight:32)
            }
            .accessibilityIdentifier("trackingPointsButton")
        }
        .toggleStyle(.button).buttonStyle(.bordered)
        .tint(Color(red:0.35,green:0.87,blue:0.82))
    }
}

struct CameraPreview: View {
    let session: AVCaptureSession?
    let packet: CameraPacket?
    let aspect: Double
    let overlay: CameraPreviewOverlay?
    let rotation: Double
    let showsVideo: Bool

    var body: some View {
        ZStack {
            // Keep the preview connection stable; toggles enable only this
            // display connection, not the independent Vision data output.
            CameraVideoPreview(session:session, rotation:rotation, visible:showsVideo)
            LandmarkPreview(packet:packet, aspect:overlay?.aspect ?? aspect, overlay:overlay)
        }
        .background(Color(red:0.045,green:0.065,blue:0.09))
        .clipShape(RoundedRectangle(cornerRadius:20))
        .overlay(RoundedRectangle(cornerRadius:20).stroke(Color.white.opacity(0.07),lineWidth:1))
    }
}

private struct CameraVideoPreview: UIViewRepresentable {
    let session: AVCaptureSession?
    let rotation: Double
    let visible: Bool
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.videoGravity = .resizeAspect
        view.previewLayer.session = session
        updateUIView(view, context:context)
        return view
    }
    func updateUIView(_ view: PreviewView, context: Context) {
        view.isHidden = !visible
        guard let connection = view.previewLayer.connection else { return }
        if connection.isEnabled != visible { connection.isEnabled = visible }
        let angle = CGFloat(rotation)
        if connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            if !connection.isVideoMirrored { connection.isVideoMirrored = true }
        }
    }
    static func dismantleUIView(_ view: PreviewView, coordinator: ()) { view.previewLayer.session = nil }
}

private struct LandmarkPreview: View {
    let packet: CameraPacket?
    let aspect: Double
    let overlay: CameraPreviewOverlay?
    private func color(_ role: CameraPreviewOverlay.Role) -> Color {
        switch role {
        case .body: return .yellow
        case .leftHand: return .red
        case .rightHand: return .blue
        case .unknownHand: return .gray
        case .face: return .white
        }
    }
    var body: some View {
        Canvas { context,size in
            let a = max(0.1,aspect)
            let width = min(size.width,size.height*a), height = width/a
            let x0 = (size.width-width)/2, y0 = (size.height-height)/2
            func point(_ x: Double, _ y: Double) -> CGPoint {
                .init(x:x0+(1-x)*width, y:y0+(1-y)*height)
            }
            // Upright, unmirrored detector coordinates receive exactly the
            // same horizontal mirror and aspect-fit rectangle as the video.
            if let overlay {
                for line in overlay.lines {
                    var path = Path()
                    path.move(to:point(line.start.x,line.start.y)); path.addLine(to:point(line.end.x,line.end.y))
                    let style: StrokeStyle
                    switch line.style {
                    case .landmark: style = .init(lineWidth:1)
                    case .knuckleFit: style = .init(lineWidth:2, dash:[4,3])
                    case .gripAxis: style = .init(lineWidth:3, lineCap:.round)
                    }
                    context.stroke(path, with:.color(color(line.role).opacity(line.style == .landmark ? 0.5 : 0.95)), style:style)
                }
                for dot in overlay.dots {
                    let p = point(dot.position.x,dot.position.y), radius = dot.anchorInput ? 3.5 : 2.0
                    let path = Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2))
                    if dot.anchorInput && dot.confidence >= 0.45 {
                        context.fill(path, with:.color(color(dot.role)))
                    } else {
                        context.stroke(path, with:.color(color(dot.role).opacity(dot.confidence >= 0.45 ? 0.8 : 0.35)), lineWidth:1)
                    }
                }
            }
            for (position,color,radius) in [(packet?.left?.position,Color.red,8.0),
                                            (packet?.right?.position,Color.blue,8.0),
                                            (packet?.head?.position,Color.white,6.0)] {
                guard let position, position.count == 2 else { continue }
                let p = point(position[0],position[1])
                let path = Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2))
                context.fill(path,with:.color(color))
                context.stroke(path,with:.color(.black.opacity(0.6)),lineWidth:1)
            }
        }
        .allowsHitTesting(false)
    }
}

#Preview("Preview controls off") {
    CameraPreviewControls(showsVideo:.constant(false), showsPoints:.constant(false)).padding().preferredColorScheme(.dark)
}
#Preview("Preview controls on") {
    CameraPreviewControls(showsVideo:.constant(true), showsPoints:.constant(true)).padding().preferredColorScheme(.dark)
}
