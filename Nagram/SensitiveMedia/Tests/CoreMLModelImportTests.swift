import Foundation

// Standalone host test. Supply a classifier followed by three image/label pairs
// with distinct, unambiguous predictions from that classifier.
// swiftc Nagram/SensitiveMedia/Sources/{NagramCoreMLModelStore,NagramCoreMLSensitiveMediaAnalyzer}.swift Nagram/SensitiveMedia/Tests/CoreMLModelImportTests.swift -o /tmp/model-import-test
@main
private enum CoreMLModelImportTests {
    static func main() async throws {
        let arguments = CommandLine.arguments
        precondition(arguments.count == 8, "Pass MODEL IMAGE1 LABEL1 IMAGE2 LABEL2 IMAGE3 LABEL3")
        let model = URL(fileURLWithPath: arguments[1])
        let images = [2, 4, 6].map { URL(fileURLWithPath: arguments[$0]) }
        let labels = [arguments[3], arguments[5], arguments[7]]
        let selected = Set(labels.prefix(2))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = NagramCoreMLModelStore(directory: directory)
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

        let reopened = NagramCoreMLModelStore(directory: directory)
        let restored = try await reopened.prepareCurrent()
        precondition(restored.labels == draft.labels && restored.selectedLabels == [labels[2]])
        precondition(reopened.current?.identifier == second.identifier)
        try await reopened.save(restored, selectedLabels: [])
        guard let empty = reopened.current else { preconditionFailure("The empty selection must be preserved") }
        try await check(empty, against: [false, false, false])
        print("PASS imported labels, multiselection, changed policy, active reader, restart and empty selection")
    }
}
