import XCTest
import CameraTracking

final class CameraCapturePlanTests: XCTestCase {
    private func format(_ width: Int, _ height: Int, _ rates: ClosedRange<Double>...) -> CameraCapturePlan.Format {
        .init(width: width, height: height, frameRateRanges: rates)
    }
    func testTinySixtyFPSFormatsDoNotDisplaceUsefulTrackingResolution() throws {
        let plan = try XCTUnwrap(CameraCapturePlan.select(from:[
            format(192,144,1...60),format(320,240,1...60),format(640,480,1...60),format(1280,960,1...60)]))
        XCTAssertEqual(plan.formatIndex,2)
        XCTAssertEqual(plan.outputWidth,640); XCTAssertEqual(plan.outputHeight,480)
        let wide = try XCTUnwrap(CameraCapturePlan.select(from:[format(192,144,1...60),format(1280,720,1...60)]))
        XCTAssertEqual(wide.outputWidth,640); XCTAssertEqual(wide.outputHeight,360)
        let fallback = try XCTUnwrap(CameraCapturePlan.select(from:[format(192,144,1...60),format(320,240,1...60)]))
        XCTAssertEqual(fallback.outputWidth,320); XCTAssertEqual(fallback.outputHeight,240)
    }
    func testSelectsSupportedSixtyFPSInsteadOfPresetThirtyFPS() throws {
        let plan = try XCTUnwrap(CameraCapturePlan.select(from: [
            format(640, 480, 1...30), format(1280, 960, 30...60), format(1920, 1080, 1...60)]))
        XCTAssertEqual(plan.formatIndex, 1)
        XCTAssertEqual(plan.outputWidth, 640); XCTAssertEqual(plan.outputHeight, 480)
        XCTAssertEqual(CameraCapturePlan.framesPerSecond, 60)
    }
    func testNativeSixtyFPSVGAWinsOverLargerSensorFormats() throws {
        let plan = try XCTUnwrap(CameraCapturePlan.select(from: [
            format(1920, 1440, 1...60), format(640, 480, 30...60), format(1280, 960, 1...120)]))
        XCTAssertEqual(plan.formatIndex, 1)
    }
    func testWideFormatKeepsAspectWithoutUpscalingOrRequestingInvalidDimensions() throws {
        let plan = try XCTUnwrap(CameraCapturePlan.select(from: [format(1920, 1080, 1...60)]))
        XCTAssertEqual(plan.outputWidth, 640); XCTAssertEqual(plan.outputHeight, 360)
        let smaller = try XCTUnwrap(CameraCapturePlan.select(from: [format(320, 240, 1...60)]))
        XCTAssertEqual(smaller.outputWidth, 320); XCTAssertEqual(smaller.outputHeight, 240)
    }
    func testDoesNotPretendUnsupportedOrDisjointFrameRatesSupportSixty() {
        XCTAssertNil(CameraCapturePlan.select(from: [format(640, 480, 1...30), format(1280, 720, 90...120)]))
        XCTAssertNil(CameraCapturePlan.select(from: [format(640, 480, 1...59.94, 90...120)]))
        XCTAssertNotNil(CameraCapturePlan.select(from: [format(640, 480, 1...30, 60...60)]))
    }
    func testScaledBuffersAreEvenAndExactlyMatchSensorAspect() throws {
        let plan = try XCTUnwrap(CameraCapturePlan.select(from: [format(1920, 1088, 1...60)]))
        XCTAssertLessThanOrEqual(plan.outputWidth, 640); XCTAssertLessThanOrEqual(plan.outputHeight, 480)
        XCTAssertEqual(plan.outputWidth % 2, 0); XCTAssertEqual(plan.outputHeight % 2, 0)
        XCTAssertEqual(plan.outputWidth * 1088, plan.outputHeight * 1920)
        XCTAssertNil(CameraCapturePlan.select(from: [format(0, 480, 1...60)]))
    }
}
