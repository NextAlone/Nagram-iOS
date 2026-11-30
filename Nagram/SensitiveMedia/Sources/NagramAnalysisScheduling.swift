struct NagramResourceVerdictReuse {
    let stable: Bool
    let allowsDisk: Bool

    var memory: Bool { stable }
    var disk: Bool { stable && allowsDisk }
}

enum NagramImageEvidence {
    case tiny
    case progressive(bytes: Int64, firstScan: Int64, displayBytes: Int64)
    case complete

    var canClear: Bool {
        switch self {
        case .tiny: return false
        case let .progressive(bytes, firstScan, displayBytes): return bytes > firstScan && bytes >= displayBytes
        case .complete: return true
        }
    }
}

public enum NagramSensitiveMediaState: Equatable {
    case unmasked
    case pending
    case sensitive

    init(result: Bool?, canClear: Bool, evidence: NagramImageEvidence) {
        switch result {
        case true?: self = .sensitive
        case false? where canClear && evidence.canClear: self = .unmasked
        default: self = .pending
        }
    }

    static func combined(_ states: [Self]) -> Self {
        if states.contains(.sensitive) { return .sensitive }
        if states.contains(.unmasked) { return .unmasked }
        return .pending
    }
}

// A full-file verdict takes precedence over any intermediate video frames.
struct NagramAnalysisWork<Input> {
    private var file: Input?
    private var snapshot: Input?
    private var receivedFile = false

    var next: Input? { file ?? snapshot }

    mutating func offer(_ input: Input, isSnapshot: Bool) -> Bool {
        if isSnapshot {
            snapshot = input
        } else {
            guard !receivedFile else { return false }
            receivedFile = true
            file = input
        }
        return true
    }

    mutating func take() -> (input: Input, isSnapshot: Bool) {
        if let file {
            self.file = nil
            return (file, false)
        }
        let latest = snapshot!
        snapshot = nil
        return (latest, true)
    }

    mutating func retryFile() { receivedFile = false }
}

// Keep one of the two classifier slots available to still images, even during long videos.
struct NagramAnalysisScheduler<Job: AnyObject> {
    private var waiting: [Job] = []
    private var running = 0
    private var videoRunning = false

    mutating func enqueue(_ job: Job) { waiting.append(job) }

    mutating func remove(_ job: Job) { waiting.removeAll { $0 === job } }

    mutating func startNext(isVideo: (Job) -> Bool) -> (Job, Bool)? {
        guard running < 2,
              let index = waiting.firstIndex(where: { !videoRunning || !isVideo($0) }) else { return nil }
        let job = waiting.remove(at: index)
        let video = isVideo(job)
        running += 1
        if video { videoRunning = true }
        return (job, video)
    }

    mutating func finished(isVideo: Bool) {
        running -= 1
        if isVideo { videoRunning = false }
    }
}

struct AnalysisRecord: Codable {
    var verdict: Bool?
    var sampledTimes: [Int64] = []

    enum Update: Equatable {
        case finished(Bool?)
        case continueSampling(firstClear: Bool, added: Int)
    }

    mutating func accept(verdict: Bool?, times: [Int64], isSnapshot: Bool, observesRanges: Bool) -> Update {
        if let verdict, !isSnapshot || verdict {
            self = AnalysisRecord(verdict: verdict)
            return .finished(verdict)
        }
        guard observesRanges else { return .finished(nil) }
        let firstClear = sampledTimes.isEmpty
        let added = addSamples(times)
        return .continueSampling(firstClear: firstClear && added > 0, added: added)
    }

    // Preserve the initial samples and recent ranges as the download advances. Eviction
    // permits rechecking an older seek without allowing a long video's disk record to grow.
    private mutating func addSamples(_ times: [Int64]) -> Int {
        var seen = Set(sampledTimes)
        let additions = times.filter { seen.insert($0).inserted }
        sampledTimes.append(contentsOf: additions)
        if sampledTimes.count > 256 {
            sampledTimes.removeSubrange(8 ..< sampledTimes.count - 248)
        }
        return additions.count
    }
}
