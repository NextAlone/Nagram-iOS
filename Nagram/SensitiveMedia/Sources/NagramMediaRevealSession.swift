import AccountContext
import Foundation
import TelegramCore

/// Only live views of this exact message attachment can pass a reveal to one another.
final class NagramMediaRevealSession {
    private static let sessions = NSMapTable<NSString, NagramMediaRevealSession>.strongToWeakObjects()
    var policy: Int?
    var state: NagramSensitiveMediaState?

    static func session(context: AccountContext, messageId: EngineMessage.Id?, media: EngineMedia) -> NagramMediaRevealSession? {
        guard let messageId, let mediaId = media.id else { return nil }
        let resource: String
        switch media {
        case let .image(image):
            guard let representation = largestImageRepresentation(image.representations) else { return nil }
            resource = representation.resource.id.stringRepresentation
        case let .file(file):
            resource = file.resource.id.stringRepresentation
        default:
            return nil
        }
        let key = "\(context.account.id.int64)/\(messageId)/\(mediaId)/\(resource)" as NSString
        if let session = sessions.object(forKey: key) { return session }
        let session = NagramMediaRevealSession()
        sessions.setObject(session, forKey: key)
        return session
    }
}
