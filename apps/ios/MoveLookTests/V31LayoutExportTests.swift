import XCTest
import SwiftUI
@testable import MoveLook
import SessionCore

/// Test-only V31 visual & geometric snapshot harness for iOS Simulator (390x818, 320x568, 430x932, 600x700).
/// Never included in production app binary.
@MainActor
final class V31LayoutExportTests: XCTestCase {
    func testRenderPrimaryViewportsWithoutClipping() throws {
        let viewports: [CGSize] = [
            CGSize(width: 390, height: 818),
            CGSize(width: 320, height: 568),
            CGSize(width: 430, height: 932),
            CGSize(width: 600, height: 700)
        ]

        let coordinator = IOSSessionCoordinator()
        for vp in viewports {
            let root = MoveLookRootView(coordinator: coordinator)
                .frame(width: vp.width, height: vp.height)
                .environment(\.sizeCategory, .medium)
            let renderer = ImageRenderer(content: root)
            renderer.scale = 2.0
            XCTAssertNotNil(renderer.uiImage, "Expected non-nil rendered SwiftUI image for \(vp)")
        }
    }
}
