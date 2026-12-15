import XCTest
@testable import KatasymbolLabel

final class KatasymbolBLETests: XCTestCase {
    func testNamesFromTheApps() {
        XCTAssertTrue(KatasymbolBLE.looksLikeKatasymbol(name: "T0138A2507010001"))
        XCTAssertTrue(KatasymbolBLE.looksLikeKatasymbol(name: " t0181b "))
        XCTAssertTrue(KatasymbolBLE.looksLikeKatasymbol(name: "Katasymbol E13"))
        XCTAssertTrue(KatasymbolBLE.looksLikeKatasymbol(name: "SUPVAN-E11"))
        XCTAssertFalse(KatasymbolBLE.looksLikeKatasymbol(name: "D110_M-1234"))
        XCTAssertFalse(KatasymbolBLE.looksLikeKatasymbol(name: "AirPods"))
        XCTAssertFalse(KatasymbolBLE.looksLikeKatasymbol(name: nil))
        XCTAssertFalse(KatasymbolBLE.looksLikeKatasymbol(name: ""))
    }

    func testServiceTableOrder() {
        XCTAssertEqual(KatasymbolBLE.services.first?.write, "FFE9")
        XCTAssertEqual(KatasymbolBLE.services.last?.service, "FEE7")
        XCTAssertEqual(KatasymbolBLE.services.last?.write, KatasymbolBLE.services.last?.notify)
    }
}
