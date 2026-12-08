@testable import NagramSettings
import XCTest

final class ChatSwipeLayoutTests: XCTestCase {
    func testMovingAcrossSidesAndReorderingRoundTripsInDisplayOrder() {
        var layout = NagramChatSwipeLayout.default
        XCTAssertEqual(layout.buttons(in: .swipeRight), [.read, .pin])
        XCTAssertEqual(layout.buttons(in: .swipeLeft), [.mute, .delete, .archive])

        layout.move(.archive, to: .swipeRight, at: 1)
        layout.move(.read, to: .swipeRight, at: 2)
        layout.move(.delete, to: .hidden)
        XCTAssertEqual(layout.buttons(in: .swipeRight), [.archive, .pin, .read])
        XCTAssertEqual(layout.buttons(in: .swipeLeft), [.mute])
        XCTAssertEqual(layout.buttons(in: .hidden), [.delete])
        XCTAssertEqual(NagramChatSwipeLayout(stored: layout.stored), layout)
    }

    func testAllButtonsCanStayHiddenAfterReload() {
        var layout = NagramChatSwipeLayout.default
        for button in NagramChatSwipeButton.allCases {
            layout.move(button, to: .hidden)
        }
        let restored = NagramChatSwipeLayout(stored: layout.stored)
        XCTAssertEqual(restored.buttons(in: .swipeRight), [])
        XCTAssertEqual(restored.buttons(in: .swipeLeft), [])
        XCTAssertEqual(restored.buttons(in: .hidden), NagramChatSwipeButton.allCases)
    }

    func testIncompleteSyncedValuesRetainEachKnownActionExactlyOnce() {
        let layout = NagramChatSwipeLayout(stored: [
            "swipeRight": ["archive", "unknown"],
            "hidden": ["delete", "archive", "delete"]
        ])
        XCTAssertEqual(layout.buttons(in: .swipeRight), [.archive, .read, .pin])
        XCTAssertEqual(layout.buttons(in: .swipeLeft), [.mute])
        XCTAssertEqual(layout.buttons(in: .hidden), [.delete])
    }
}
