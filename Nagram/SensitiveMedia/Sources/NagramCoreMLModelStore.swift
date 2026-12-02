import CoreML
import Foundation

public enum NagramCoreMLModelImportError: Error {
    case unsupportedFormat
    case incompatibleModel
    case unreadable
    case storage
    case staleDraft

    // The compiler and file providers may wrap a filesystem error in their own domain.
    init(_ error: Error, fallback: Self) {
        self = Self.isStorageError(error) ? .storage : fallback
    }

    private static func isStorageError(_ error: Error) -> Bool {
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileWriteOutOfSpace, .fileWriteNoPermission, .fileWriteVolumeReadOnly, .fileWriteUnknown, .fileWriteFileExists:
                return true
            default:
                break
            }
        }
        if let posix = error as? POSIXError, [.ENOSPC, .EDQUOT, .EROFS].contains(posix.code) { return true }
        return (error as NSError).underlyingErrors.contains(where: isStorageError)
    }
}

// The store and its classifier share this lease. Retiring a generation removes its
// files only after the last outstanding classifier has finished using them.
private final class ImportedModelFiles {
    let url: URL
    var retired = false

    init(_ url: URL) { self.url = url }

    deinit {
        guard retired else { return }
        let url = self.url
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: url) }
    }
}

private struct SavedModel: Codable {
    let id: UUID? // nil for a bundled model, whose file is never removed.
    let name: String
    var selectedLabels: Set<String> = []
    var revision = UUID()
}

struct NagramCoreMLModel: Equatable {
    let analyzer: NagramCoreMLSensitiveMediaAnalyzer
    fileprivate let saved: SavedModel
    fileprivate let url: URL
    fileprivate let files: ImportedModelFiles?
    var identifier: String { saved.revision.uuidString }
    var displayName: String { saved.name }
    var hasMaskedLabels: Bool { !saved.selectedLabels.isEmpty }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.identifier == rhs.identifier }
}

// A draft retains its immutable compiled weights. An uncommitted import is removed on release.
public final class NagramCoreMLModelDraft: @unchecked Sendable {
    public var displayName: String { saved.name }
    public var labels: [String] { classifier.labels }
    public var selectedLabels: Set<String> { saved.selectedLabels }
    fileprivate let store: NagramCoreMLModelStore
    fileprivate let baseIdentifier: String?
    fileprivate let saved: SavedModel
    fileprivate let url: URL
    fileprivate let files: ImportedModelFiles?
    fileprivate let classifier: NagramCoreMLSensitiveMediaAnalyzer.Classifier

    fileprivate init(store: NagramCoreMLModelStore, baseIdentifier: String?, saved: SavedModel, url: URL,
                     files: ImportedModelFiles?, classifier: NagramCoreMLSensitiveMediaAnalyzer.Classifier) {
        self.store = store
        self.baseIdentifier = baseIdentifier
        self.saved = saved
        self.url = url
        self.files = files
        self.classifier = classifier
    }
}

// Imports and saves run on one queue. Readers take an immutable snapshot under the lock.
public final class NagramCoreMLModelStore: @unchecked Sendable {
    static let shared = NagramCoreMLModelStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NagramCoreMLModels", isDirectory: true),
        bundledURL: NagramCoreMLSensitiveMediaAnalyzer.bundledModelURL
    )
    public static let didChange = Notification.Name("NagramCoreMLModelStore.didChange")

    public static var importedModelName: String? {
        guard let model = shared.current, model.files != nil else { return nil }
        return model.displayName
    }

    public static func prepareModel(from url: URL) async throws -> NagramCoreMLModelDraft {
        try await shared.prepare(from: url)
    }

    public static func prepareCurrentModel() async throws -> NagramCoreMLModelDraft {
        try await shared.prepareCurrent()
    }

    public static func saveModel(_ draft: NagramCoreMLModelDraft, selectedLabels: Set<String>) async throws {
        try await shared.save(draft, selectedLabels: selectedLabels)
    }

    private let directory: URL
    private let queue = DispatchQueue(label: "NagramSensitiveMedia.modelImport", qos: .userInitiated)
    private let lock = NSLock()
    private var active: NagramCoreMLModel?
    private var activeLoadFailed = false

    var current: NagramCoreMLModel? {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    var loadFailed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeLoadFailed
    }

    var detectionConfiguration: (model: NagramCoreMLModel, loadFailed: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        guard let active, active.hasMaskedLabels else { return nil }
        return (active, activeLoadFailed)
    }

    func refreshHealth() async {
        _ = await current?.analyzer.prepareForAnalysis(refreshFromDisk: true)
    }

    private func snapshot(_ saved: SavedModel, at url: URL, files: ImportedModelFiles?, classifier: NagramCoreMLSensitiveMediaAnalyzer.Classifier? = nil) -> NagramCoreMLModel {
        let analyzer = NagramCoreMLSensitiveMediaAnalyzer(modelURL: url, selectedLabels: saved.selectedLabels, classifier: classifier, keepAlive: files) { [weak self, revision = saved.revision] failed in
            self?.setLoadFailed(failed, revision: revision)
        }
        return NagramCoreMLModel(analyzer: analyzer, saved: saved, url: url, files: files)
    }

    private func setLoadFailed(_ failed: Bool, revision: UUID) {
        lock.lock()
        let changed = active?.saved.revision == revision && activeLoadFailed != failed
        if changed { activeLoadFailed = failed }
        lock.unlock()
        if changed { notifyChange() }
    }

    private func notifyChange() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: self) }
    }

    init(directory: URL, bundledURL: URL? = nil) {
        self.directory = directory
        let manifest = directory.appendingPathComponent("active.json")
        let saved = (try? Data(contentsOf: manifest)).flatMap { try? JSONDecoder().decode(SavedModel.self, from: $0) }
        if let saved, let id = saved.id {
            let url = directory.appendingPathComponent(id.uuidString + ".mlmodelc", isDirectory: true)
            activeLoadFailed = !FileManager.default.fileExists(atPath: url.path)
            active = snapshot(saved, at: url, files: ImportedModelFiles(url))
        }
        if active == nil, let bundledURL {
            let name = bundledURL.deletingPathExtension().lastPathComponent
            let configuration = saved.flatMap { $0.id == nil && $0.name == name ? $0 : nil } ?? SavedModel(id: nil, name: name)
            active = snapshot(configuration, at: bundledURL, files: nil)
        }
        // After a process interruption a staging directory or an unpublished generation may remain.
        let retained = active?.files?.url.lastPathComponent
        queue.async {
            let files = FileManager.default
            guard saved != nil || !files.fileExists(atPath: manifest.path),
                  let items = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
            for url in items where url.lastPathComponent != retained {
                let name = url.deletingPathExtension().lastPathComponent
                if UUID(uuidString: name) != nil, ["staging", "mlmodelc"].contains(url.pathExtension) {
                    try? files.removeItem(at: url)
                }
            }
        }
    }

    private func perform<T>(_ body: @escaping @Sendable (Progress) throws -> T) async throws -> T {
        let progress = Progress(totalUnitCount: 1)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result {
                        if progress.isCancelled { throw CancellationError() }
                        return try body(progress)
                    })
                }
            }
        } onCancel: {
            progress.cancel()
        }
    }

    func prepare(from source: URL) async throws -> NagramCoreMLModelDraft {
        try await perform { try self.prepare(from: source, progress: $0) }
    }

    func prepareCurrent() async throws -> NagramCoreMLModelDraft {
        try await perform { progress in
            guard let model = self.current, let classifier = NagramCoreMLSensitiveMediaAnalyzer.Classifier(at: model.url) else {
                throw NagramCoreMLModelImportError.incompatibleModel
            }
            if progress.isCancelled { throw CancellationError() }
            return NagramCoreMLModelDraft(store: self, baseIdentifier: model.identifier, saved: model.saved, url: model.url, files: model.files,
                classifier: classifier)
        }
    }

    func save(_ draft: NagramCoreMLModelDraft, selectedLabels: Set<String>) async throws {
        try await perform { _ in
            let previous = self.current
            guard draft.store === self, draft.baseIdentifier == previous?.identifier else { throw NagramCoreMLModelImportError.staleDraft }
            guard selectedLabels.isSubset(of: Set(draft.labels)) else { throw NagramCoreMLModelImportError.incompatibleModel }
            if let previous, previous.url == draft.url, selectedLabels == draft.selectedLabels { return }
            var saved = draft.saved
            saved.revision = UUID()
            saved.selectedLabels = selectedLabels
            let model = self.snapshot(saved, at: draft.url, files: draft.files, classifier: draft.classifier)
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                try JSONEncoder().encode(saved).write(to: self.directory.appendingPathComponent("active.json"), options: .atomic)
            } catch { throw NagramCoreMLModelImportError.storage }
            self.lock.lock()
            if self.active?.files !== model.files { self.active?.files?.retired = true }
            model.files?.retired = false
            self.active = model
            self.activeLoadFailed = false
            self.lock.unlock()
            self.notifyChange()
        }
    }

    private func prepare(from source: URL, progress: Progress) throws -> NagramCoreMLModelDraft {
        let ext = source.pathExtension.lowercased()
        guard source.isFileURL, ["mlmodel", "mlpackage", "mlmodelc"].contains(ext) else { throw NagramCoreMLModelImportError.unsupportedFormat }
        if progress.isCancelled { throw CancellationError() }
        let id = UUID()
        let saved = SavedModel(id: id, name: source.lastPathComponent)
        let staging = directory.appendingPathComponent(id.uuidString + ".staging", isDirectory: true)
        let input = staging.appendingPathComponent("input." + ext)
        let compiled = directory.appendingPathComponent(id.uuidString + ".mlmodelc", isDirectory: true)
        let files = FileManager.default
        do {
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            var root = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? root.setResourceValues(values)
        } catch { throw NagramCoreMLModelImportError.storage }
        defer { try? files.removeItem(at: staging) }

        try Self.copySelectedModel(source, to: input, directoryExpected: ext != "mlmodel")
        if ext == "mlpackage" { try Self.validatePackage(at: input) }
        if progress.isCancelled { throw CancellationError() }

        let lease = ImportedModelFiles(compiled)
        lease.retired = true
        if ext == "mlmodelc" {
            do { try files.moveItem(at: input, to: compiled) } catch { throw NagramCoreMLModelImportError.storage }
        } else {
            let result: URL
            do {
                result = try MLModel.compileModel(at: input)
            } catch {
                throw NagramCoreMLModelImportError(error, fallback: .incompatibleModel)
            }
            defer { try? files.removeItem(at: result) }
            do { try files.moveItem(at: result, to: compiled) } catch { throw NagramCoreMLModelImportError.storage }
        }
        guard let classifier = NagramCoreMLSensitiveMediaAnalyzer.Classifier(at: compiled), classifier.canClassifyImages() else {
            throw NagramCoreMLModelImportError.incompatibleModel
        }
        if progress.isCancelled { throw CancellationError() }
        return NagramCoreMLModelDraft(store: self, baseIdentifier: current?.identifier, saved: saved, url: compiled,
            files: lease, classifier: classifier)
    }

    private static func copySelectedModel(_ source: URL, to destination: URL, directoryExpected: Bool) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var copied = false
        var copyError = NagramCoreMLModelImportError.unreadable
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &error) { url in
            do {
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]
                func validate(_ url: URL) throws -> Bool {
                    let info = try url.resourceValues(forKeys: keys)
                    guard info.isSymbolicLink != true, info.isAliasFile != true,
                          info.isRegularFile == true || info.isDirectory == true else { throw NagramCoreMLModelImportError.unreadable }
                    return info.isDirectory == true
                }
                guard try validate(url) == directoryExpected else {
                    copyError = .unsupportedFormat
                    return
                }
                try FileManager.default.copyItem(at: url, to: destination)
                if directoryExpected {
                    var failed = false
                    guard let entries = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in failed = true; return false }) else { return }
                    for case let child as URL in entries { _ = try validate(child) }
                    guard !failed else { return }
                }
                copied = true
            } catch {
                copyError = NagramCoreMLModelImportError(error, fallback: .unreadable)
            }
        }
        if let error {
            throw NagramCoreMLModelImportError(error, fallback: .unreadable)
        }
        guard copied else { throw copyError }
    }

    private static func validatePackage(at url: URL) throws {
        struct Manifest: Decodable {
            struct Item: Decodable { let path: String }
            let rootModelIdentifier: String
            let itemInfoEntries: [String: Item]
        }
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Manifest.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let root = manifest.itemInfoEntries[manifest.rootModelIdentifier], root.path.lowercased().hasSuffix(".mlmodel") else {
            throw NagramCoreMLModelImportError.incompatibleModel
        }
        let directory = url.appendingPathComponent("Data", isDirectory: true)
        for item in manifest.itemInfoEntries.values {
            let components = item.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !item.path.contains("\\"), !item.path.utf8.contains(0),
                  FileManager.default.fileExists(atPath: directory.appendingPathComponent(item.path).path) else {
                throw NagramCoreMLModelImportError.incompatibleModel
            }
        }
    }
}
