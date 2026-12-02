import CoreGraphics
import Foundation

// From the repository root, generate a black clip that turns white from seconds 8 to 10:
// ffmpeg -f lavfi -i "color=black:s=64x64:r=4:d=12" -vf "drawbox=color=white:t=fill:enable='between(t,8,10)'" -c:v libx264 -y /tmp/nagram-coreml-video.mp4
// swiftc Nagram/SensitiveMedia/Sources/{NagramCoreMLVideoAnalysis,NagramIncompleteVideoScans}.swift Nagram/SensitiveMedia/Tests/CoreMLVideoTests.swift -o /tmp/nagram-coreml-video-tests
// /tmp/nagram-coreml-video-tests /tmp/nagram-coreml-video.mp4
@main
private enum CoreMLVideoTests {
    private static func isWhite(_ image: CGImage) -> Bool {
        var pixel: UInt8 = 0
        withUnsafeMutablePointer(to: &pixel) { pointer in
            let context = CGContext(data: pointer, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel > 200
    }

    static func main() async throws {
        precondition(CommandLine.arguments.count == 2, "Pass the path of the generated test clip")
        let video = URL(fileURLWithPath: CommandLine.arguments[1])
        var inspected = 0
        let latePositive = try await nagramAnalyzeCoreMLVideo(at: video) { image in
            inspected += 1
            return inspected == 1 ? nil : isWhite(image)
        }
        precondition(latePositive == true && inspected == 5, "The 9-second sample should stop analysis, even after an unknown frame")

        inspected = 0
        let negative = try await nagramAnalyzeCoreMLVideo(at: video) { _ in
            inspected += 1
            return false
        }
        precondition(negative == false && inspected == 6)

        inspected = 0
        let transient = try await nagramAnalyzeCoreMLVideo(at: video) { _ in
            inspected += 1
            return inspected == 3 ? nil : false
        }
        precondition(transient == false && inspected == 7, "Only the transiently failed sample needs retrying")

        enum PredictionError: Error { case failed }
        inspected = 0
        let afterError = try await nagramAnalyzeCoreMLVideo(at: video) { image in
            inspected += 1
            if inspected == 1 { throw PredictionError.failed }
            return isWhite(image)
        }
        precondition(afterError == true && inspected == 5, "A later match takes precedence over an earlier error")

        inspected = 0
        do {
            _ = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: "failed-frame") { image in
                inspected += 1
                if isWhite(image) { throw PredictionError.failed }
                return false
            }
            preconditionFailure("An unresolved prediction error must reach the preview")
        } catch PredictionError.failed {}
        precondition(inspected == 7)
        inspected = 0
        let repaired = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: "failed-frame") { _ in
            inspected += 1
            return false
        }
        precondition(repaired == false && inspected == 1)

        inspected = 0
        let resumeKey = "clip-model-A"
        let incomplete = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: resumeKey) { image in
            inspected += 1
            return isWhite(image) ? nil : false
        }
        precondition(incomplete == nil && inspected == 7, "Persistent failures must keep the whole video unknown")

        inspected = 0
        let otherModel = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: "clip-model-B") { _ in
            inspected += 1
            return false
        }
        precondition(otherModel == false && inspected == 6, "A different model or selection must start a new scan")

        let task = Task {
            try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: resumeKey) { image in
                precondition(isWhite(image), "Resuming must skip previously cleared samples")
                withUnsafeCurrentTask { $0?.cancel() }
                return false
            }
        }
        do {
            _ = try await task.value
            preconditionFailure("Cancellation during classification must discard the verdict")
        } catch is CancellationError {}
        inspected = 0
        let recovered = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: resumeKey) { image in
            inspected += 1
            return isWhite(image)
        }
        precondition(recovered == true && inspected == 1, "The unresolved frame must still be checked after cancellation")
        inspected = 0
        _ = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: resumeKey) { _ in
            inspected += 1
            return false
        }
        precondition(inspected == 6, "Completing a scan must release its temporary checkpoint")

        let interruptedKey = "interrupted-clip"
        let interrupted = Task {
            var attempt = 0
            return try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: interruptedKey) { _ in
                attempt += 1
                if attempt == 3 { withUnsafeCurrentTask { $0?.cancel() } }
                return false
            }
        }
        do {
            _ = try await interrupted.value
            preconditionFailure("The interrupted scan must not finish")
        } catch is CancellationError {}
        inspected = 0
        let resumed = try await nagramAnalyzeCoreMLVideo(at: video, resumeKey: interruptedKey) { _ in
            inspected += 1
            return false
        }
        precondition(resumed == false && inspected == 4, "Only the two samples finished before cancellation can be reused")
        print("PASS late positive, all negative, transient retry, partial resume, model isolation and cancellation")
    }
}
