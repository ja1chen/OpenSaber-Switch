import XCTest
@testable import SaberCore

final class GripGeometryTests:XCTestCase {
    func testCanonicalBasisAndParentOnlyRotation() {
        let p=Vector3(x:0.1,y:0.2,z:1.5),c=CameraBasis.canonical(p)
        XCTAssertEqual(c,Vector3(x:0.1,y:-0.2,z:-1.5));XCTAssertEqual(CameraBasis.canonical(c),p)
        let s=CameraBasis.cFromOptical
        XCTAssertEqual(s.rotate(.init(x:0,y:1,z:0)).y,-1,accuracy:1e-9)
        XCTAssertEqual(s.rotate(.init(x:1,y:0,z:0)).dot(s.rotate(.init(x:0,y:1,z:0)).cross(s.rotate(.init(x:0,y:0,z:1)))),1,accuracy:1e-9)
        let q=Quaternion.rotation(.init(x:0,y:0,z:.pi/3)),v=Vector3(x:0.2,y:0.3,z:0.4)
        XCTAssertLessThan(((s*q).rotate(v)-CameraBasis.canonical(q.rotate(v))).length,1e-9)
    }
    func testAspectPlaneAndDisplayMirrorDoNotChangeState() {
        let size=ImageSize(width:1920,height:1080),a=Point2(x:0.5,y:0.5)
        let dx=CameraBasis.plane(.init(x:a.x+100/1920,y:a.y),size:size)-CameraBasis.plane(a,size:size)
        let dy=CameraBasis.plane(.init(x:a.x,y:a.y+100/1080),size:size)-CameraBasis.plane(a,size:size)
        XCTAssertEqual(dx.length,dy.length,accuracy:1e-9)
        XCTAssertEqual(CameraBasis.image(CameraBasis.plane(a,size:size),size:size),a)
    }
    func testRadialGripRatherThanLongitudinal() {
        let hand=ObservationFixtures.hand(side:.left,centre:.init(x:0.5,y:0.5))
        var radial=GripProfile(side:.left);radial.rotationH_G=Quaternion.rotation(.init(x:0,y:0,z:-.pi/2))
        let grip=GripPoseEstimator.estimate(hand,size:.init(width:640,height:640),profile:radial,depth:false)
        XCTAssertNotNil(grip.direction2D)
        XCTAssertEqual(grip.direction2D!.x,1,accuracy:1e-9);XCTAssertEqual(grip.direction2D!.y,0,accuracy:1e-9)
        XCTAssertNil(grip.positionC);XCTAssertNil(grip.orientationC_G)
    }
    func testDefaultPalmAndRotatedOffsetEquivariance() {
        var frame=ObservationFixtures.frame(sequence:1,time:0,metric:true)
        var h=frame.hands[0]
        let w=h.surfaces.first { $0.name == .wrist }!.positionC
        let initial=GripPoseEstimator.estimate(h,size:frame.imageSize,profile:.init(side:.left),depth:true)
        XCTAssertEqual(initial.positionC!.y-w.y,0.0656,accuracy:1e-9)
        var legacy=GripProfile(side:.left);legacy.id="radial-default-v1";legacy.anchorFraction=0.45
        let recorded=GripPoseEstimator.estimate(h,size:frame.imageSize,profile:legacy,depth:true)
        XCTAssertEqual(recorded.positionC!.y-w.y,0.036,accuracy:1e-9)
        XCTAssertLessThan((initial.orientationC_G!.rotate(.init(x:0,y:1,z:0)) - .init(x:cos(25*Double.pi/180),y:sin(25*Double.pi/180),z:0)).length,1e-9)
        let q=Quaternion.rotation(.init(x:0.2,y:0.1,z:.pi/2)),offset=Vector3(x:0.1,y:0.1,z:-0.2)
        for i in h.surfaces.indices { h.surfaces[i].positionC=q.rotate(h.surfaces[i].positionC)+offset }
        let after=GripPoseEstimator.estimate(h,size:frame.imageSize,profile:.init(side:.left),depth:true)
        XCTAssertLessThan((after.positionC!-(q.rotate(initial.positionC!)+offset)).length,1e-9)
        XCTAssertLessThan(after.orientationC_G!.angle(to:q*initial.orientationC_G!),1e-7)
        var profile=GripProfile(side:.left);profile.offsetHMetres = .init(x:0.02,y:0,z:0)
        frame.hands[0].surfaces = h.surfaces
        let adjusted=GripPoseEstimator.estimate(h,size:frame.imageSize,profile:profile,depth:true)
        XCTAssertLessThan((adjusted.positionC!-after.positionC!-q.rotate(.init(x:0.02,y:0,z:0))).length,1e-9)
    }
    func testMissingAndDegenerateLandmarksNeverInventOrientation() {
        var f=ObservationFixtures.frame(sequence:1,time:0,metric:true),h=f.hands[0]
        var radial=GripProfile(side:.left);radial.rotationH_G=Quaternion.rotation(.init(x:0,y:0,z:-.pi/2))
        h.joints.removeAll { $0.name == .indexMCP || $0.name == .littleMCP }
        var grip=GripPoseEstimator.estimate(h,size:f.imageSize,profile:radial,depth:true)
        // Two separated, anatomically ordered MCPs still observe a 2D axis.
        // The missing palm triangle cannot provide a full 3D frame.
        XCTAssertNotNil(grip.direction2D)
        XCTAssertEqual(grip.direction2D!.x,1,accuracy:1e-9);XCTAssertEqual(grip.direction2D!.y,0,accuracy:1e-9)
        XCTAssertNil(grip.orientationC_G);XCTAssertNotNil(grip.positionC)
        h=f.hands[0];h.surfaces.removeAll { $0.name != .wrist }
        grip=GripPoseEstimator.estimate(h,size:f.imageSize,profile:.init(side:.left),depth:true)
        XCTAssertEqual(grip.positionSemantic,.legacyWristSurface);XCTAssertNil(grip.orientationC_G)
        f.hands[0].surfaces[1].positionC=f.hands[0].surfaces[4].positionC
        grip=GripPoseEstimator.estimate(f.hands[0],size:f.imageSize,profile:.init(side:.left),depth:true)
        XCTAssertNil(grip.orientationC_G)
    }
    func testQuaternionSignsFullAngleAndHalfTurnTie() {
        let q=Quaternion.rotation(.init(x:0,y:0,z:.pi/2))
        XCTAssertEqual(q.rotate(.init(x:1,y:0,z:0)).y,1,accuracy:1e-9)
        XCTAssertEqual(q.rotationVector.length,.pi/2,accuracy:1e-9)
        XCTAssertEqual(q.angle(to:q.negated),0,accuracy:1e-8)
        let half=Quaternion(x:0,y:0,z:1,w:0)
        let a=Quaternion.slerp(.identity,half,0.5),b=Quaternion.slerp(.identity,half.negated,0.5)
        XCTAssertEqual(a,b);XCTAssertEqual(a.rotationVector.length,.pi/2,accuracy:1e-9)
        XCTAssertNil(Quaternion(x:0,y:0,z:0,w:0).sanitized)
        XCTAssertNil(Quaternion(x:.nan,y:0,z:0,w:1).sanitized)
    }
    func testDepthLUTSkewAndPixelCentre() {
        let lens=DepthLensCalibration(referenceWidth:640,referenceHeight:480,intrinsic:[200,20,320,0,200,240,0,0,1],distortionCenter:.init(x:300,y:200),radialRectification:[0.1,0.1])
        let p=lens.cameraPoint(pixel:.init(x:400,y:300),width:640,height:480,depth:1)!
        XCTAssertEqual(p.x,0.415,accuracy:1e-9);XCTAssertEqual(p.y,0.35,accuracy:1e-9)
        let ideal=DepthLensCalibration(referenceWidth:640,referenceHeight:480,intrinsic:[200,0,320,0,200,240,0,0,1],distortionCenter:.init(x:320,y:240),radialRectification:[0,0])
        let point=ideal.cameraPoint(pixel:.init(x:160.5,y:120.5),width:320,height:240,depth:2)!
        XCTAssertEqual(point,Vector3(x:0.01,y:0.01,z:2))
        let v=Point2(x:0.2,y:0.8)
        let expected=[Point2(x:0.2,y:0.2),.init(x:0.2,y:0.8),.init(x:0.8,y:0.8),.init(x:0.8,y:0.2)]
        for (n,r) in [DepthImageRotation.up,.right,.down,.left].enumerated() {
            XCTAssertLessThan(r.rawNormalized(vision:v).distance(to:expected[n]),1e-9)
        }
    }
    func testDepthHolesAndMixedSurface() {
        let centre=Point2(x:0.5,y:0.5)
        XCTAssertNil(DepthPatchSampler.sample(center:centre,radius:2,width:15,height:15,range:0.15...3,value:{ x,y in x == 7 && y == 7 ? .nan:1 }))
        XCTAssertNil(DepthPatchSampler.sample(center:centre,radius:2,width:15,height:15,range:0.15...3,value:{ x,_ in x<7 ? 1:2 }))
        XCTAssertNil(DepthPatchSampler.sample(center:.init(x:0,y:0),radius:2,width:15,height:15,range:0.15...3,value:{ _,_ in 1 }))
    }
    func testWireVersionUnitsAndQuaternionValidation() throws {
        var f=ObservationFixtures.frame(sequence:1,time:1,metric:true)
        var m=SaberWireMessage(type:.handObservationV3);m.handObservation=f
        var decoder=SaberFrameDecoder();let messages=try decoder.append(SaberWireCodec.encode(m));XCTAssertEqual(messages,[m])
        f.coordinateSpace="cameraOpticalRightDownForward";XCTAssertThrowsError(try f.validate())
        f=ObservationFixtures.frame(sequence:1,time:1,metric:true);f.hands[0].surfaces[0].positionC.z=1;XCTAssertThrowsError(try f.validate())
        var legacy=DepthPoseFrame(sessionID:"old",sourceID:"old",sequence:1,captureUptimeSeconds:1,calibrationID:"c",imageSize:.init(width:640,height:480),quality:.singlePerson,hands:[])
        legacy.hands=[.init(side:.left,position:.init(x:0,y:0,z:-1),confidence:1,validDepthFraction:1,depthMADMetres:0)]
        XCTAssertThrowsError(try legacy.validate())
    }
    func testKnownMountingCalibrationAndWindowRequirements() {
        let e=Quaternion.rotation(.init(x:0.1,y:0.2,z:0.3)),x=Quaternion.rotation(.init(x:0.3,y:0,z:0))
        let pairs=(0..<25).map { n -> (time:Double,imu:Quaternion,visual:Quaternion,uncertainty:Double) in
            let q=Quaternion.rotation(.init(x:0,y:0.001*Double(n),z:0));return (Double(n)/25,q,e*q*x,0.005)
        }
        let aligned=ControllerAlignment.calibrate(controllerID:"test",epoch:1,id:"c",mounting:x,pairs:pairs)
        XCTAssertNotNil(aligned);XCTAssertLessThan(aligned!.eCameraReference.angle(to:e),1e-7)
        XCTAssertNil(ControllerAlignment.calibrate(controllerID:"test",epoch:1,id:"c",mounting:x,pairs:Array(pairs.prefix(10))))
    }
}
