import Foundation
import XCTest

final class SensitiveMediaLogicTests: XCTestCase {
    private func verdict(_ scores: [String: Float], probabilities: Bool = true) -> Bool? {
        nagramCoreMLVerdict(scores: scores, selectedLabels: ["porn", "sexy"], hasCompleteProbabilities: probabilities)
    }

    func testSelectedProbabilitiesIncludeHalfAndPreserveTopClass() {
        XCTAssertEqual(verdict(["neutral": 0.5, "porn": 0.3, "sexy": 0.2]), true)
        XCTAssertEqual(verdict(["neutral": 0.45, "porn": 0.45, "sexy": 0.1]), true)
        XCTAssertEqual(verdict(["neutral": 0.51, "porn": 0.29, "sexy": 0.2]), false)
        XCTAssertEqual(verdict(["neutral": 0.35, "porn": 0.4, "drawings": 0.25]), true)
        XCTAssertEqual(nagramCoreMLVerdict(scores: ["porn": 1], selectedLabels: [], hasCompleteProbabilities: true), false)
    }

    func testRawPartialAndInvalidScores() {
        XCTAssertEqual(verdict(["neutral": 0.5, "porn": 0.3, "sexy": 0.2], probabilities: false), false)
        XCTAssertEqual(verdict(["neutral": 0.8, "porn": 0.4, "sexy": 0.3]), false)
        XCTAssertEqual(verdict(["neutral": 1.5, "porn": 0.9, "other": -1.4]), false)
        XCTAssertNil(verdict(["neutral": 3, "porn": 3]))
        XCTAssertEqual(verdict(["porn": 3, "sexy": 3]), true)
        XCTAssertNil(verdict(["porn": .nan]))
        XCTAssertNil(verdict([:]))
    }

    func testOverlappingScansMergeAndIgnoreLateResultsAfterCompletion() {
        let scans = IncompleteVideoScans.shared
        let key = UUID().uuidString
        let first = scans.resume(key)
        let second = scans.resume(key)
        XCTAssertEqual(first.id, second.id)
        scans.finish(key, id: first.id, completed: false, cleared: IndexSet(integer: 1))
        scans.finish(key, id: second.id, completed: false, cleared: IndexSet(integer: 4))
        XCTAssertEqual(scans.resume(key).cleared, IndexSet([1, 4]))
        scans.finish(key, id: second.id, completed: true, cleared: [])
        let fresh = scans.resume(key)
        XCTAssertNotEqual(fresh.id, first.id)
        scans.finish(key, id: first.id, completed: false, cleared: IndexSet(integer: 2))
        XCTAssertTrue(scans.resume(key).cleared.isEmpty)
    }

    func testSampleTimeReadsLegacyRecordsAndPreservesRequestedTime() throws {
        let times = [NagramVideoSampleTime(actual: 467), NagramVideoSampleTime(actual: 467, requested: 500)]
        let json = Data("[467,[467,500]]".utf8)
        XCTAssertEqual(try JSONDecoder().decode([NagramVideoSampleTime].self, from: json), times)
        XCTAssertEqual(try JSONEncoder().encode(times), json)
    }

    func testFailureIsDistinctFromWaitingAndPreservesSensitiveMatches() {
        XCTAssertEqual(NagramSensitiveMediaState.combined([.pending, .pending]), .pending)
        XCTAssertEqual(NagramSensitiveMediaState.combined([.pending, .failed]), .failed)
        XCTAssertEqual(NagramSensitiveMediaState.combined([.failed, .sensitive]), .sensitive)
    }

    func testOriginalPhotoVerdictSupersedesFailedThumbnail() {
        XCTAssertEqual(NagramSensitiveMediaState.combined([.failed, .unmasked], originalPhotos: [1]), .unmasked)
        XCTAssertEqual(NagramSensitiveMediaState.combined([.failed, .unmasked], originalPhotos: [0]), .failed)
        XCTAssertEqual(NagramSensitiveMediaState.combined([.sensitive, .unmasked], originalPhotos: [1]), .sensitive)
    }
}
