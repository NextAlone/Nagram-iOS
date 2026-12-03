import NagramSettings
import XCTest

final class LocalPinnedChatOrderTests: XCTestCase {
    private let ids: [Int64] = [41, 8, 16, 23]

    func testMoveBeforeAndAfterAnotherPin() {
        XCTAssertEqual(NagramSettings.reorderedLocalPinnedChatIds(ids, moving: 23, relativeTo: 8, after: false), [41, 23, 8, 16])
        XCTAssertEqual(NagramSettings.reorderedLocalPinnedChatIds(ids, moving: 41, relativeTo: 16, after: true), [8, 16, 41, 23])
    }

    func testStaleDragNeverRestoresAnUnpinnedPeer() {
        XCTAssertNil(NagramSettings.reorderedLocalPinnedChatIds(ids, moving: 99, relativeTo: 8, after: true))
        XCTAssertNil(NagramSettings.reorderedLocalPinnedChatIds(ids, moving: 8, relativeTo: 99, after: true))
    }

    func testDropOnSelfOrAtTheSamePositionHasNoEffect() {
        XCTAssertNil(NagramSettings.reorderedLocalPinnedChatIds(ids, moving: 8, relativeTo: 8, after: false))
        XCTAssertNil(NagramSettings.reorderedLocalPinnedChatIds(ids, moving: 8, relativeTo: 16, after: false))
    }
}
