import Foundation

// From the repository root:
// swiftc Nagram/SensitiveMedia/Sources/NagramAnalysisScheduling.swift submodules/DirectMediaImageCache/Sources/DirectMediaProgressiveSize.swift Nagram/SensitiveMedia/Tests/AnalysisSchedulingTests.swift -o /tmp/analysis-tests
// /tmp/analysis-tests
@main
private enum AnalysisSchedulingTests {
    private final class Job {
        let video: Bool
        init(video: Bool) { self.video = video }
    }

    static func main() throws {
        let privateResource = NagramResourceVerdictReuse(stable: true, allowsDisk: false)
        precondition(privateResource.memory && !privateResource.disk)
        let immutable = NagramResourceVerdictReuse(stable: true, allowsDisk: true)
        precondition(immutable.memory && immutable.disk)
        let mutable = NagramResourceVerdictReuse(stable: false, allowsDisk: true)
        precondition(!mutable.memory && !mutable.disk)

        let sizes: [Int32] = [10, 20, 30, 40, 50]
        func verdict(_ result: Bool?, _ evidence: NagramImageEvidence, stillPhoto: Bool = false, canClear: Bool = true) -> NagramSensitiveMediaState {
            NagramSensitiveMediaState(result: result, canClear: canClear && evidence.canClear(stillPhoto: stillPhoto))
        }
        func prefix(_ count: Int64, at width: Int) -> NagramImageEvidence {
            .progressive(bytes: count, firstScan: Int64(sizes[0]), displayBytes: directMediaProgressiveSize(width: width, sizes: sizes))
        }
        let pendingFull = verdict(nil, .complete)
        let tiny = verdict(false, .tiny)
        let scanZero = verdict(false, prefix(10, at: 64))
        precondition(NagramSensitiveMediaState.combined([pendingFull, tiny, scanZero]) == .pending)
        precondition(verdict(false, prefix(30, at: 150)) == .unmasked)
        precondition(verdict(false, prefix(30, at: 280)) == .pending)
        precondition(verdict(false, prefix(50, at: 280)) == .unmasked)
        precondition(verdict(false, prefix(50, at: 800)) == .pending)
        precondition(verdict(false, .complete) == .unmasked)
        precondition(verdict(false, .complete, canClear: false) == .pending)
        precondition(NagramSensitiveMediaState.combined([verdict(true, .tiny), .unmasked]) == .sensitive)
        precondition(NagramSensitiveMediaState.combined([verdict(true, prefix(10, at: 150)), .unmasked]) == .sensitive)

        for preview in [NagramImageEvidence.tiny, prefix(10, at: 800), .complete] {
            let cleanPreview = verdict(false, preview, stillPhoto: true)
            let sensitiveOriginal = verdict(true, .complete, stillPhoto: true)
            precondition(NagramSensitiveMediaState.combined([cleanPreview, pendingFull]) == .unmasked)
            precondition(NagramSensitiveMediaState.combined([cleanPreview, sensitiveOriginal]) == .sensitive)
            precondition(NagramSensitiveMediaState.combined([verdict(true, preview, stillPhoto: true), .unmasked]) == .sensitive)
        }

        var queue = NagramAnalysisScheduler<Job>()
        let videoA = Job(video: true)
        let videoB = Job(video: true)
        let image = Job(video: false)
        queue.enqueue(videoA)
        queue.enqueue(videoB)
        precondition(queue.startNext(isVideo: { $0.video })?.0 === videoA)
        precondition(queue.startNext(isVideo: { $0.video }) == nil)
        queue.enqueue(image)
        precondition(queue.startNext(isVideo: { $0.video })?.0 === image)
        queue.finished(isVideo: false)
        queue.finished(isVideo: true)
        precondition(queue.startNext(isVideo: { $0.video })?.0 === videoB)
        queue.finished(isVideo: true)
        queue.enqueue(image)
        queue.remove(image)
        precondition(queue.startNext(isVideo: { $0.video }) == nil)

        var work = NagramAnalysisWork<Int>()
        precondition(work.offer(1, isSnapshot: true))
        precondition(work.offer(2, isSnapshot: true))
        precondition(work.offer(3, isSnapshot: false))
        precondition(!work.offer(4, isSnapshot: false))
        precondition(work.take() == (3, false))
        precondition(work.take() == (2, true))
        precondition(work.next == nil)
        work.retryFile()
        precondition(work.offer(4, isSnapshot: false))
        precondition(work.take() == (4, false))

        var record = AnalysisRecord()
        let firstSample = NagramVideoSampleTime(actual: 0)
        precondition(record.accept(verdict: nil, times: [], isSnapshot: true, observesRanges: true) == .continueSampling(firstClear: false, added: 0))
        precondition(record.accept(verdict: false, times: [firstSample, firstSample], isSnapshot: true, observesRanges: true) == .continueSampling(firstClear: true, added: 1))
        precondition(record.verdict == nil)
        precondition(record.accept(verdict: false, times: [firstSample], isSnapshot: true, observesRanges: true) == .continueSampling(firstClear: false, added: 0))
        let times = (1 ... 600).map { NagramVideoSampleTime(actual: Int64($0)) }
        precondition(record.accept(verdict: false, times: times, isSnapshot: true, observesRanges: true) == .continueSampling(firstClear: false, added: 600))
        precondition(record.sampledTimes.count == 256 && record.sampledTimes.first == firstSample && record.sampledTimes.last?.actual == 600)
        let restored = try JSONDecoder().decode(AnalysisRecord.self, from: JSONEncoder().encode(record))
        precondition(restored.verdict == nil && restored.sampledTimes == record.sampledTimes)
        var legacy = try JSONDecoder().decode(AnalysisRecord.self, from: Data(#"{"sampledTimes":[467]}"#.utf8))
        precondition(legacy.sampledTimes == [NagramVideoSampleTime(actual: 467)])
        let alias = NagramVideoSampleTime(actual: 467, requested: 500)
        precondition(legacy.accept(verdict: false, times: [alias], isSnapshot: true, observesRanges: true) == .continueSampling(firstClear: false, added: 1))
        precondition(legacy.accept(verdict: false, times: [alias], isSnapshot: true, observesRanges: true) == .continueSampling(firstClear: false, added: 0))
        let restoredAlias = try JSONDecoder().decode(AnalysisRecord.self, from: JSONEncoder().encode(legacy))
        precondition(restoredAlias.sampledTimes == [NagramVideoSampleTime(actual: 467), alias])
        precondition(record.accept(verdict: true, times: [], isSnapshot: true, observesRanges: true) == .finished(true))
        precondition(record.verdict == true && record.sampledTimes.isEmpty)
        precondition(record.accept(verdict: false, times: [], isSnapshot: false, observesRanges: true) == .finished(false))
        precondition(record.verdict == false && record.sampledTimes.isEmpty)
        var failedImage = AnalysisRecord()
        precondition(failedImage.accept(verdict: nil, times: [], isSnapshot: false, observesRanges: false) == .finished(nil))
        print("PASS display evidence, grid width changes, cache policy, scheduling, coalescing, cancellation, sampled verdicts and disk round-trip")
    }

}
