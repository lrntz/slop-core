import XCTest
@testable import SlopCoreKit

final class SlopCoreKitSmokeTests: XCTestCase {
    func testAppTargetVersion() {
        XCTAssertEqual(SlopCoreKit.appTargetVersion, 3)
    }
}
