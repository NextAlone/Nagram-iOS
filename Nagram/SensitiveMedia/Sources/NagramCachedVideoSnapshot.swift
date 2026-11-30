import SwiftSignalKit
import TelegramCore

struct NagramCachedVideoSnapshot {
    let path: String
    let size: Int64
    let ranges: [Range<Int64>]
}

func nagramCachedVideoSnapshots(resources: TelegramEngine.Resources, resource: EngineMediaResource, size: Int64?) -> Signal<NagramCachedVideoSnapshot, NoError> {
    guard let size = [resource._asResource().size, size].compactMap({ $0 }).first(where: { $0 > 0 }) else {
        return .complete()
    }
    let path = resources.partialResourcePath(id: resource.id)
    return resources.resourceRangesStatus(resource: resource)
    |> mapToThrottled { coverage -> Signal<NagramCachedVideoSnapshot, NoError> in
        return deferred {
            let ranges = coverage.ranges
            guard let first = ranges.first, first.lowerBound == 0, first.upperBound < size,
                  let last = ranges.last, last.upperBound <= size else {
                return .complete()
            }
            // Emit the first prefix immediately and keep the latest coverage while blocks arrive.
            let snapshot = NagramCachedVideoSnapshot(path: path, size: size, ranges: Array(ranges))
            return .single(snapshot)
            |> then(.complete() |> delay(1.0, queue: .concurrentDefaultQueue()))
        }
    }
}
