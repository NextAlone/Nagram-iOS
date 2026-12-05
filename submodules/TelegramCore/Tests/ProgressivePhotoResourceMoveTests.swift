import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class ProgressivePhotoResourceMoveTests: XCTestCase {
    private static let tempBoxInitialized: Bool = {
        TempBox.initializeShared(
            basePath: NSTemporaryDirectory() + "ProgressivePhotoResourceMoveTests-TempBox",
            processType: "tests",
            launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000)
        )
        return true
    }()

    private var basePath: String!
    private var mediaBox: MediaBox!

    override func setUp() {
        super.setUp()
        XCTAssertTrue(ProgressivePhotoResourceMoveTests.tempBoxInitialized)
        self.basePath = NSTemporaryDirectory() + "ProgressivePhotoResourceMoveTests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
        self.mediaBox = MediaBox(basePath: self.basePath, isMainProcess: true)
    }

    private func settle(_ mediaBox: MediaBox) {
        mediaBox.dataQueue.sync {}
        for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
            let semaphore = DispatchSemaphore(value: 0)
            let disposable = storageBox.get(ids: []).start(completed: {
                semaphore.signal()
            })
            let _ = semaphore.wait(timeout: .now() + 10.0)
            disposable.dispose()
        }
    }

    override func tearDown() {
        if let mediaBox = self.mediaBox {
            self.settle(mediaBox)
        }
        self.mediaBox = nil
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private func cloudRepresentation(progressiveSizes: [Int32]) -> TelegramMediaImageRepresentation {
        let resource = CloudPhotoSizeMediaResource(
            datacenterId: 2,
            photoId: 42,
            accessHash: 100,
            sizeSpec: "w",
            size: progressiveSizes.last.map(Int64.init),
            fileReference: nil
        )
        return TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 2560, height: 1920),
            resource: resource,
            progressiveSizes: progressiveSizes,
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
    }

    func testAllowsNonProgressiveCloudRepresentation() {
        let local = LocalFileMediaResource(fileId: 1)
        let cloud = self.cloudRepresentation(progressiveSizes: [])
        XCTAssertTrue(localImageMatchesCloudScans(local.id, cloud: cloud, mediaBox: self.mediaBox))
    }

    func testMatchesWhenLocalByteSizeEqualsLastProgressiveScan() {
        let local = LocalFileMediaResource(fileId: 2)
        self.mediaBox.storeResourceData(local.id, data: Data(repeating: 0xab, count: 4096), synchronous: true)
        let cloud = self.cloudRepresentation(progressiveSizes: [512, 1536, 4096])
        XCTAssertTrue(localImageMatchesCloudScans(local.id, cloud: cloud, mediaBox: self.mediaBox))
    }

    func testRejectsWhenServerReencodedToDifferentSize() {
        let local = LocalFileMediaResource(fileId: 3)
        self.mediaBox.storeResourceData(local.id, data: Data(repeating: 0xab, count: 8192), synchronous: true)
        let cloud = self.cloudRepresentation(progressiveSizes: [512, 1536, 4096])
        XCTAssertFalse(localImageMatchesCloudScans(local.id, cloud: cloud, mediaBox: self.mediaBox))
    }

    func testRejectsWhenLocalResourceIsMissing() {
        let local = LocalFileMediaResource(fileId: 4)
        let cloud = self.cloudRepresentation(progressiveSizes: [512, 1536, 4096])
        XCTAssertFalse(localImageMatchesCloudScans(local.id, cloud: cloud, mediaBox: self.mediaBox))
    }
}
