import AccountContext
import DeviceAccess
import Foundation
import Photos
import SwiftSignalKit
import TelegramCore
import UniformTypeIdentifiers

private let gifExportQueue = Queue(name: "NagramGifExport", qos: .userInitiated)

public func nagramIsGifForExport(_ file: TelegramMediaFile) -> Bool {
    guard !file.isSticker, !file.isCustomEmoji, !file.isInstantVideo else {
        return false
    }
    return (file.isVideo && file.isAnimated) || file.mimeType.lowercased() == "image/gif" || file.fileName?.lowercased().hasSuffix(".gif") == true
}

public func nagramSaveGifToCameraRoll(context: AccountContext, fileReference: FileMediaReference, userLocation: MediaResourceUserLocation) -> Signal<Bool, NoError> {
    let file = fileReference.media
    let resources = context.engine.resources
    return resources.fetch(reference: fileReference.resourceReference(file.resource), userLocation: userLocation, userContentType: MediaResourceUserContentType(file: file), reportResultStatus: true)
    |> map { _ in true }
    |> `catch` { _ -> Signal<Bool, NoError> in
        return .single(false)
    }
    |> mapToSignal { fetched -> Signal<Bool, NoError> in
        guard fetched else { return .single(false) }
        return deferred {
            guard let path = resources.completedResourcePath(id: EngineMediaResource(file.resource).id, pathExtension: file.isVideo ? "mp4" : "gif") else {
                return .single(false)
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gif")
            do {
                try nagramExportGif(from: URL(fileURLWithPath: path), to: url)
                return nagramSaveTemporaryImageToCameraRoll(context: context, url: url, typeIdentifier: UTType.gif.identifier)
            } catch {
                return .single(false)
            }
        }
        |> runOn(gifExportQueue)
    }
    |> then(.single(false))
    |> take(1)
}

/// Takes ownership of a temporary image and removes it once Photos has finished reading it.
public func nagramSaveTemporaryImageToCameraRoll(context: AccountContext, url: URL, typeIdentifier: String) -> Signal<Bool, NoError> {
    return Signal { subscriber in
        let finish: (Bool) -> Void = { success in
            try? FileManager.default.removeItem(at: url)
            subscriber.putNext(success)
            subscriber.putCompletion()
        }
        DeviceAccess.authorizeAccess(to: .mediaLibrary(.save), presentationData: context.sharedContext.currentPresentationData.with { $0 }, present: { controller, arguments in
            context.sharedContext.presentGlobalController(controller, arguments)
        }, openSettings: context.sharedContext.applicationBindings.openSettings, { authorized in
            guard authorized else {
                finish(false)
                return
            }
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = url.lastPathComponent
            options.uniformTypeIdentifier = typeIdentifier
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: options)
            }, completionHandler: { success, _ in
                finish(success)
            })
        })
        return EmptyDisposable
    }
}
