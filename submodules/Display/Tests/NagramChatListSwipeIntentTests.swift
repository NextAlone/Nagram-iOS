import UIKit
import XCTest
@testable import Display

// MARK: NAGRAM
final class NagramChatListSwipeIntentTests: XCTestCase {
    private func intent(_ x: CGFloat, _ y: CGFloat, sharedWithRow: Bool = true) -> UIGestureRecognizer.State {
        return InteractiveTransitionGestureRecognizer.horizontalIntentState(absTranslationX: x, absTranslationY: y, sharesSwipeWithRowActions: sharedWithRow)
    }

    func testSlowDiagonalSwipeStaysWithFolderPager() {
        XCTAssertEqual(self.intent(7, 6), .possible)
        XCTAssertEqual(self.intent(14, 12), .began)
    }

    func testShortVerticalDriftCanTurnIntoPaging() {
        XCTAssertEqual(self.intent(0, 6), .possible)
        XCTAssertEqual(self.intent(14, 8), .began)
    }

    func testVerticalSwipeIsReleasedAtRowRejectionThreshold() {
        XCTAssertEqual(self.intent(9, 10), .possible)
        XCTAssertEqual(self.intent(9, 11), .failed)
        XCTAssertEqual(self.intent(11, 11), .failed)
    }

    func testClearlyHorizontalSwipeStillBeginsEarly() {
        XCTAssertEqual(self.intent(8, 2), .possible)
        XCTAssertEqual(self.intent(9, 2), .began)
        XCTAssertEqual(self.intent(9, 2, sharedWithRow: false), .began)
    }

    func testUnsharedSwipeKeepsStrictHorizontalIntent() {
        XCTAssertEqual(self.intent(7, 6, sharedWithRow: false), .failed)
        XCTAssertEqual(self.intent(14, 8, sharedWithRow: false), .failed)
    }

    func testEdgeDirectionsMatchSwipeDirection() {
        XCTAssertTrue(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(-12, firstLocationX: 360, width: 390, edgeWidth: 65, allowedDirections: [.left]))
        XCTAssertFalse(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(12, firstLocationX: 360, width: 390, edgeWidth: 65, allowedDirections: [.left]))
        XCTAssertTrue(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(12, firstLocationX: 20, width: 390, edgeWidth: 65, allowedDirections: [.right]))
        XCTAssertFalse(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(-12, firstLocationX: 20, width: 390, edgeWidth: 65, allowedDirections: [.right]))
        XCTAssertTrue(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(12, firstLocationX: 20, width: 390, edgeWidth: 65, allowedDirections: [.rightEdge]))
        XCTAssertFalse(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(-12, firstLocationX: 20, width: 390, edgeWidth: 65, allowedDirections: [.rightEdge]))
        XCTAssertTrue(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(-12, firstLocationX: 200, width: 390, edgeWidth: 65, allowedDirections: [.leftCenter]))
        XCTAssertFalse(InteractiveTransitionGestureRecognizer.allowsHorizontalTranslation(12, firstLocationX: 200, width: 390, edgeWidth: 65, allowedDirections: [.leftCenter]))
    }
}
