import XCTest
import ChatListV2Model

// MARK: NAGRAM — The scroll rules with the screen's fold passed in: 0 for the root list while Nagram hides its top search
// field (`bottomBarSettings.topSearchVisible`; the old screen's `currentSearchScrollHeight`, CLCN:141-149), and the
// search field's 54 by default, which the other tests pin.
final class ChatListV2NagramSearchFoldTests: XCTestCase {
    func test_defaultFoldIsTheSearchFields() {
        XCTAssertEqual(chatListV2HeaderInput(.known(120)), chatListV2HeaderInput(.known(120), searchFold: ChatListV2HeaderMetrics.searchFold))
        XCTAssertEqual(chatListV2HeaderInput(.unknown), ChatListV2HeaderMetrics.searchFold)
        XCTAssertEqual(ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: true), ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: true, searchFold: 54))
    }

    /// The header takes no positive offset (CLCN:2159: `min(mainOffset, currentSearchScrollHeight())`), and a list
    /// scrolled past its top or without rows reads as the header at rest.
    func test_headerInput_noFold() {
        XCTAssertEqual(chatListV2HeaderInput(.known(120), searchFold: 0), 0)
        XCTAssertEqual(chatListV2HeaderInput(.known(20), searchFold: 0), 0)
        XCTAssertEqual(chatListV2HeaderInput(.known(0.05), searchFold: 0), 0)
        XCTAssertEqual(chatListV2HeaderInput(.known(-30), searchFold: 0), -30)
        XCTAssertEqual(chatListV2HeaderInput(.unknown, searchFold: 0), 0)
        XCTAssertEqual(chatListV2HeaderInput(ChatListV2ScrollOffset.none, searchFold: 0), 0)
    }

    /// No release stops for a fold that is not there (CLCN:2744: `navigationScrollHeights.search > 0.0 && …`); the
    /// stories strip's range still stops one.
    func test_releaseStops_noFold() {
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(20), velocityPointsPerMs: 0.5, storiesInset: 0, searchFold: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(0), velocityPointsPerMs: 0, storiesInset: 0, searchFold: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(300), velocityPointsPerMs: 0, storiesInset: 0, searchFold: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .unknown, velocityPointsPerMs: 0, storiesInset: 96, searchFold: 0))
        XCTAssertTrue(chatListV2ReleaseStops(offset: .known(-40), velocityPointsPerMs: 0, storiesInset: 96, searchFold: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(-40), velocityPointsPerMs: 0.9, storiesInset: 96, searchFold: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(-40), velocityPointsPerMs: 0, storiesInset: 0, searchFold: 0))
    }

    /// Nothing snaps at positive offsets (CLCN:2786); the strip snaps as before.
    func test_snapTarget_noFold() {
        XCTAssertNil(chatListV2SnapTarget(offset: .known(10), storiesInset: 0, storiesUnlocked: false, searchFold: 0))
        XCTAssertNil(chatListV2SnapTarget(offset: .known(27), storiesInset: 0, storiesUnlocked: false, searchFold: 0))
        XCTAssertNil(chatListV2SnapTarget(offset: .known(54), storiesInset: 96, storiesUnlocked: true, searchFold: 0))
        XCTAssertNil(chatListV2SnapTarget(offset: .known(0), storiesInset: 96, storiesUnlocked: true, searchFold: 0))
        XCTAssertNil(chatListV2SnapTarget(offset: .unknown, storiesInset: 96, storiesUnlocked: true, searchFold: 0))
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(-50), storiesInset: 96, storiesUnlocked: true, searchFold: 0), -96)
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(-50), storiesInset: 96, storiesUnlocked: false, searchFold: 0), 0)
    }

    /// The midpoint is the fold's own.
    func test_snapTarget_midpointFollowsTheFold() {
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(19), storiesInset: 0, storiesUnlocked: false, searchFold: 40), 0)
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(20), storiesInset: 0, storiesUnlocked: false, searchFold: 40), 40)
        XCTAssertNil(chatListV2SnapTarget(offset: .known(40), storiesInset: 0, storiesUnlocked: false, searchFold: 40))
    }

    /// With no fold a list rests at its top, where CoreList pins the first row itself: no pin inside a fold that is gone.
    func test_restPin_noFold() {
        XCTAssertNil(chatListV2RestPin(offset: .known(0), isMoving: false, searchFold: 0))
        XCTAssertNil(chatListV2RestPin(offset: .known(20), isMoving: false, searchFold: 0))
        XCTAssertNil(chatListV2RestPin(offset: .known(54), isMoving: false, searchFold: 0))
        XCTAssertNil(chatListV2RestPin(offset: .known(-30), isMoving: false, searchFold: 0))
        XCTAssertNil(chatListV2RestPin(offset: .unknown, isMoving: false, searchFold: 0))
    }

    /// The header bends at 0 only (once: a recording's vertices are not doubled), and through the strip.
    func test_kinks_noFold() {
        XCTAssertEqual(ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: false, searchFold: 0), [0])
        XCTAssertEqual(ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: true, searchFold: 0), [0, -61, -65, -96])
    }

    /// A page that is not current keeps its place whatever positive offset the current one has: there is no fold to
    /// match (CLN:4121-4125).
    func test_matchedOffset_noFold_keepsAPagesPlace() {
        XCTAssertNil(chatListV2MatchedOffset(current: .known(300), other: .known(10), searchFold: 0))
        XCTAssertNil(chatListV2MatchedOffset(current: .known(300), other: .known(0), searchFold: 0))
        XCTAssertNil(chatListV2MatchedOffset(current: .known(0), other: .known(300), searchFold: 0))
        XCTAssertNil(chatListV2MatchedOffset(current: .known(0), other: .unknown, searchFold: 0))
        XCTAssertNil(chatListV2MatchedOffset(current: .unknown, other: .known(0), searchFold: 0))
        XCTAssertNil(chatListV2MatchedOffset(current: .unknown, other: .unknown, searchFold: 0))
        XCTAssertNil(chatListV2MatchedOffset(current: .known(0), other: .none, searchFold: 0))
    }

    /// The open stories strip is the header's: a page follows it, and comes back to its top once it has closed.
    func test_matchedOffset_noFold_followsTheStoriesStrip() {
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(-40), other: .known(0), searchFold: 0), -40)
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(-40), other: .known(300), searchFold: 0), -40)
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(-40), other: .unknown, searchFold: 0), -40)
        XCTAssertNil(chatListV2MatchedOffset(current: .known(-40), other: .known(-40), searchFold: 0))
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(0), other: .known(-40), searchFold: 0), 0)
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(300), other: .known(-40), searchFold: 0), 0)
    }
}
