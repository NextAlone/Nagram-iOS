import CoreGraphics
import Foundation

// From the repository root, generate a black clip that turns white from seconds 8 to 10:
// ffmpeg -f lavfi -i "color=black:s=64x64:r=4:d=12" -vf "drawbox=color=white:t=fill:enable='between(t,8,10)'" -c:v libx264 -y /tmp/nagram-coreml-video.mp4
// swiftc Nagram/SensitiveMedia/Sources/NagramCoreMLVideoAnalysis.swift Nagram/SensitiveMedia/Tests/CoreMLVideoTests.swift -o /tmp/nagram-coreml-video-tests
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
        let incomplete = try await nagramAnalyzeCoreMLVideo(at: video) { _ in
            inspected += 1
            return inspected == 3 ? nil : false
        }
        precondition(incomplete == nil && inspected == 6, "An unclassified frame must not produce a cached negative")

        let task = Task {
            try await nagramAnalyzeCoreMLVideo(at: video) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        }
        do {
            _ = try await task.value
            preconditionFailure("Cancellation during classification must discard the verdict")
        } catch is CancellationError {}
        print("PASS late video detection, all negative, incomplete classification and cancellation")
    }
}
