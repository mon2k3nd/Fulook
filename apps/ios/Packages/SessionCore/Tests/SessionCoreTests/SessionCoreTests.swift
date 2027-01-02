import XCTest
@testable import SessionCore

final class SessionCoreTests: XCTestCase {
    func testMlCopyBridgeInvariants() {
        let resZero = MlCopyBridge.copyStream(length: 0, read: { _, _ in 0 }, write: { _, n in Int64(n) })
        XCTAssertEqual(resZero.status, 0)
        XCTAssertEqual(resZero.written, 0)

        let resNeg = MlCopyBridge.copyStream(length: -1, read: { _, _ in 0 }, write: { _, _ in 0 })
        XCTAssertEqual(resNeg.status, 1)

        let payload = Array("hello".utf8)
        var pos = 0
        let resCancel = MlCopyBridge.copyStream(
            length: 5,
            read: { buf, want in
                let n = min(want, payload.count - pos)
                for i in 0..<n { buf[i] = payload[pos + i] }
                pos += n
                return Int64(n)
            },
            write: { _, _ in 1 },
            shouldCancel: { written in written >= 2 }
        )
        XCTAssertEqual(resCancel.status, 5)
        XCTAssertEqual(resCancel.written, 2)
    }

    func testCollisionSuffixNeverOverwrites() {
        XCTAssertEqual(
            IOSDestinationVerifier.appendCollisionSuffix(fileName: "Lịch trình.pdf", index: 1),
            "Lịch trình (1).pdf"
        )
    }
}
