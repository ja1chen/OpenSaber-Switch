import XCTest
import ImageIO
import CameraTracking

final class PhoneOrientationTests: XCTestCase {
    func testSmallTiltAndWrapDoNotBlockCapture() {
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:0),.up)
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:86),.right)
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:94),.right)
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:184),.down)
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:271),.left)
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:-3),.up)
        XCTAssertEqual(CameraOrientation.nearestQuarterTurn(degrees:45.1),.right)
        XCTAssertNil(CameraOrientation.nearestQuarterTurn(degrees:.nan))
        XCTAssertNil(CameraOrientation.nearestQuarterTurn(degrees:.infinity))
    }
}
