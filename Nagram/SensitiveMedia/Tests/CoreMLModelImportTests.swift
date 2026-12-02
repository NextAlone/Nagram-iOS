import Foundation

// Standalone host test. Supply a classifier followed by three image/label pairs
// with distinct, unambiguous predictions from that classifier.
// swiftc Nagram/SensitiveMedia/Sources/{NagramCoreMLModelStore,NagramCoreMLSensitiveMediaAnalyzer,NagramCoreMLVerdict}.swift Nagram/SensitiveMedia/Tests/CoreMLModelImportTests.swift -o /tmp/model-import-test
@main
private enum CoreMLModelImportTests {
    private static func checkImportErrors(store: NagramCoreMLModelStore, directory: URL) async throws {
        let folder = directory.appendingPathComponent("folder.mlmodel", isDirectory: true)
        let file = directory.appendingPathComponent("file.mlmodelc")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: file)
        for url in [folder, file] {
            do {
                _ = try await store.prepare(from: url)
                preconditionFailure("The extension must match the type of the selected item")
            } catch NagramCoreMLModelImportError.unsupportedFormat {}
        }

        let full = POSIXError(.ENOSPC)
        let wrapped = NSError(domain: "ModelCompiler", code: 1, userInfo: [NSUnderlyingErrorKey: full])
        precondition(NagramCoreMLModelImportError(wrapped, fallback: .incompatibleModel) == .storage)
        precondition(NagramCoreMLModelImportError(CocoaError(.fileWriteOutOfSpace), fallback: .unreadable) == .storage)
        precondition(NagramCoreMLModelImportError(CocoaError(.fileReadNoPermission), fallback: .unreadable) == .unreadable)
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        precondition(arguments.count == 8, "Pass MODEL IMAGE1 LABEL1 IMAGE2 LABEL2 IMAGE3 LABEL3")
        let model = URL(fileURLWithPath: arguments[1])
        let images = [2, 4, 6].map { URL(fileURLWithPath: arguments[$0]) }
        let labels = [arguments[3], arguments[5], arguments[7]]
        let selected = Set(labels.prefix(2))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let modelDirectory = directory.appendingPathComponent("models", isDirectory: true)
        let store = NagramCoreMLModelStore(directory: modelDirectory)
        try await checkImportErrors(store: store, directory: directory)
        let draft = try await store.prepare(from: model)
        precondition(Set(labels).count == 3 && Set(labels).isSubset(of: Set(draft.labels)))
        precondition(draft.selectedLabels.isEmpty && store.current == nil)
        try await store.save(draft, selectedLabels: selected)
        guard let first = store.current else { preconditionFailure("Saving must activate the imported model") }

        func check(_ snapshot: NagramCoreMLModel, against expected: [Bool]) async throws {
            for (image, expected) in zip(images, expected) {
                let verdict = try await snapshot.analyzer.analyzeImage(at: image)
                precondition(verdict == expected, "Unexpected classification for \(image.lastPathComponent)")
            }
        }
        try await check(first, against: [true, true, false])

        let edit = try await store.prepareCurrent()
        precondition(edit.labels == draft.labels && edit.selectedLabels == selected)
        try await store.save(edit, selectedLabels: [labels[2]])
        guard let second = store.current else { preconditionFailure("The new selection must remain active") }
        precondition(second.identifier != first.identifier)
        try await check(second, against: [false, false, true])
        try await check(first, against: [true, true, false])
        let invalidImage = directory.appendingPathComponent("invalid-image.png")
        try Data([0]).write(to: invalidImage)
        do {
            _ = try await second.analyzer.analyzeImage(at: invalidImage)
            preconditionFailure("An unusable image must report a local analysis failure")
        } catch is NagramCoreMLAnalysisFailure {}
        precondition(!store.loadFailed)
        try await check(second, against: [false, false, true])

        let reopened = NagramCoreMLModelStore(directory: modelDirectory)
        let restored = try await reopened.prepareCurrent()
        precondition(restored.labels == draft.labels && restored.selectedLabels == [labels[2]])
        precondition(reopened.current?.identifier == second.identifier)
        try await reopened.save(restored, selectedLabels: [])
        guard let empty = reopened.current else { preconditionFailure("The empty selection must be preserved") }
        try await check(empty, against: [false, false, false])

        let compiledModels = try FileManager.default.contentsOfDirectory(at: modelDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "mlmodelc" }
        precondition(compiledModels.count == 1, "The store must contain exactly one compiled model after one import")
        let delayedModel = directory.appendingPathComponent("delayed.mlmodelc", isDirectory: true)
        let analyzer = NagramCoreMLSensitiveMediaAnalyzer(modelURL: delayedModel, selectedLabels: selected)
        let readyBeforeRestore = await analyzer.prepareForAnalysis()
        precondition(!readyBeforeRestore, "Unavailable models must stop analysis before reading the media")
        try FileManager.default.copyItem(at: compiledModels[0], to: delayedModel)
        let readyAfterRestore = await analyzer.prepareForAnalysis()
        let verdict = try await analyzer.analyzeImage(at: images[0])
        precondition(readyAfterRestore && verdict == true, "The same analyzer must recover when its model becomes available")

        let compiled = compiledModels[0]
        let backup = directory.appendingPathComponent("backup.mlmodelc")
        try FileManager.default.moveItem(at: compiled, to: backup)
        await reopened.refreshHealth()
        precondition(reopened.loadFailed, "Settings must detect a removed model even when a classifier was cached")
        try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: false)
        await reopened.refreshHealth()
        precondition(reopened.loadFailed, "An empty compiled folder is not a usable model")
        try FileManager.default.removeItem(at: compiled)
        try FileManager.default.moveItem(at: backup, to: compiled)
        await reopened.refreshHealth()
        precondition(!reopened.loadFailed, "Revalidating a restored model must clear its warning")

        try FileManager.default.moveItem(at: compiled, to: backup)
        let missingAtLaunch = NagramCoreMLModelStore(directory: modelDirectory)
        guard let old = missingAtLaunch.current else { preconditionFailure("Keep the missing model's configuration") }
        precondition(old.displayName == empty.displayName && missingAtLaunch.loadFailed)
        let newDraft = try await missingAtLaunch.prepare(from: model)
        try await missingAtLaunch.save(newDraft, selectedLabels: selected)
        precondition(!missingAtLaunch.loadFailed)
        let oldReady = await old.analyzer.prepareForAnalysis(refreshFromDisk: true)
        precondition(!oldReady && !missingAtLaunch.loadFailed, "A retired generation must not change the new model's status")
        print("PASS imported labels, multiselection, changed policy, active reader, restart, empty selection, model load retry and availability")
    }
}
