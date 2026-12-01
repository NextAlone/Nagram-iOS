import AccountContext
import DirectMediaImageCache
import ImageIO
import SwiftSignalKit
import TelegramCore
import TinyThumbnail
import UIKit

/// Reuse the grid's blurred thumbnail without starting a media download.
func nagramSensitiveMediaSpoilerImage(context: AccountContext, media: EngineMedia, imageData: Signal<Data, NoError>?) -> Signal<UIImage, NoError> {
    return Signal<UIImage, NoError> { subscriber in
        let tinyData: Data?
        var resources: [EngineMediaResource]
        switch media {
        case let .image(image):
            tinyData = image.immediateThumbnailData
            resources = image.representations.map { EngineMediaResource($0.resource) }
        case let .file(file):
            tinyData = file.videoCover?.immediateThumbnailData ?? file.immediateThumbnailData
            resources = ((file.videoCover?.representations ?? []) + file.previewRepresentations).map { EngineMediaResource($0.resource) }
            if file.mimeType.hasPrefix("image/") {
                resources.append(EngineMediaResource(file.resource))
            }
        case let .webFile(file) where file.mimeType.hasPrefix("image/"):
            tinyData = nil
            resources = [EngineMediaResource(file.resource)]
        default:
            subscriber.putCompletion()
            return EmptyDisposable
        }

        if let data = tinyData.flatMap(decodeTinyThumbnail), let image = UIImage(data: data)?.cgImage, let blurred = DirectMediaImageCache.spoilerThumbnail(image) {
            subscriber.putNext(blurred)
            subscriber.putCompletion()
            return EmptyDisposable
        }

        func emitImage(from source: CGImageSource?) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 64
            ]
            if let source, let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
               let blurred = DirectMediaImageCache.spoilerThumbnail(thumbnail) {
                subscriber.putNext(blurred)
            }
        }

        let disposables = DisposableSet()
        if let imageData {
            disposables.add((imageData |> take(1) |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { data in
                emitImage(from: CGImageSourceCreateWithData(data as CFData, nil))
            }))
        }
        for resource in resources {
            if let path = context.engine.resources.completedResourcePath(id: resource.id),
               let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) {
                emitImage(from: source)
                break
            }
        }
        return disposables
    }
    |> runOn(Queue.concurrentDefaultQueue())
    |> take(1)
    |> deliverOnMainQueue
}

/// Compact composite icons cannot host a cover layer. Withhold their pixels until the preview is cleared.
public func nagramSensitiveStoryThumbnail(context: AccountContext, media: EngineMedia, display: NagramSensitiveMediaDisplay = .grid(width: 48, prefersVideoCover: false), image: Signal<UIImage?, NoError>) -> Signal<UIImage?, NoError> {
    return combineLatest(image, nagramSensitiveMediaState(context: context, peerId: nil, surface: .story, media: media, isThumbnail: true, display: display))
    |> map { image, state in state == .unmasked ? image : nil }
}
