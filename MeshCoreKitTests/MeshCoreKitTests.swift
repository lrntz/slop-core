import XCTest
@testable import MeshCoreKit

final class MeshCoreKitSmokeTests: XCTestCase {
    func testAppTargetVersion() {
        XCTAssertEqual(MeshCoreKit.appTargetVersion, 3)
    }
}
