import CoreGraphics
import Foundation
import NagramSettings
import NagramSettingsSignal
import SensitiveContentAnalysis
import SwiftSignalKit
import UIKit

protocol NagramSensitiveMediaClassifier {
    func analyzeImage(_ image: CGImage) async throws -> Bool?
    func analyzeImage(at url: URL) async throws -> Bool?
    func analyzeVideo(at url: URL, resumeKey: String?) async throws -> Bool?
}

@available(iOS 17.0, *)
private struct AppleSensitiveMediaClassifier: NagramSensitiveMediaClassifier {
    let analyzer: SCSensitivityAnalyzer

    func analyzeImage(_ image: CGImage) async throws -> Bool? {
        try await analyzer.analyzeImage(image).isSensitive
    }

    func analyzeImage(at url: URL) async throws -> Bool? {
        try await analyzer.analyzeImage(at: url).isSensitive
    }

    func analyzeVideo(at url: URL, resumeKey: String?) async throws -> Bool? {
        let handler = analyzer.videoAnalysis(forFileAt: url)
        let progress = handler.progress
        return try await withTaskCancellationHandler {
            try await handler.hasSensitiveContent().isSensitive
        } onCancel: {
            progress.cancel()
        }
    }
}

extension NagramCoreMLSensitiveMediaAnalyzer: NagramSensitiveMediaClassifier {
    func analyzeVideo(at url: URL, resumeKey: String?) async throws -> Bool? {
        do {
            return try await nagramAnalyzeCoreMLVideo(at: url, resumeKey: resumeKey) { try await self.analyzeImage($0) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw NagramCoreMLAnalysisFailure.predictionFailed
        }
    }
}

public var nagramCoreMLSensitiveMediaModelAvailable: Bool {
    NagramCoreMLModelStore.shared.current != nil
}

public var nagramCoreMLHasMaskingCategories: Bool {
    NagramCoreMLModelStore.shared.current?.hasMaskedLabels == true
}

public var nagramCoreMLModelLoadFailed: Bool {
    NagramCoreMLModelStore.shared.loadFailed
}

public func nagramRefreshCoreMLModelHealth() {
    Task(priority: .utility) { await NagramCoreMLModelStore.shared.refreshHealth() }
}

public func nagramCoreMLModelChanges() -> Signal<Void, NoError> {
    Signal { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: NagramCoreMLModelStore.didChange, object: nil, queue: .main) { _ in
            subscriber.putNext(())
        }
        subscriber.putNext(())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
}

public var nagramSensitiveMediaAnalysisAvailable: Bool {
    if #available(iOS 17.0, *) {
        return SCSensitivityAnalyzer().analysisPolicy != .disabled
    }
    return false
}

enum NagramSensitiveMediaDetector: Equatable {
    case apple(policy: Int)
    case coreML(NagramCoreMLModel, loadFailed: Bool)

    var modelLoadFailed: Bool {
        if case .coreML(_, loadFailed: true) = self { return true }
        return false
    }

    // Keep the existing Apple cache keys. A model or interpretation change gets its own namespace.
    var identifier: String {
        switch self {
        case let .apple(policy): return String(policy)
        case let .coreML(model, _): return "coreml-\(model.identifier)-2"
        }
    }

    func makeClassifier() async throws -> NagramSensitiveMediaClassifier? {
        switch self {
        case let .apple(policy):
            guard #available(iOS 17.0, *) else { return nil }
            let analyzer = SCSensitivityAnalyzer()
            guard analyzer.analysisPolicy != .disabled, analyzer.analysisPolicy.rawValue == policy else { return nil }
            return AppleSensitiveMediaClassifier(analyzer: analyzer)
        case let .coreML(model, _):
            guard await model.analyzer.prepareForAnalysis() else { throw NagramCoreMLAnalysisFailure.modelUnavailable }
            return model.analyzer
        }
    }

    static let current = Promise<NagramSensitiveMediaDetector?>(initializeOnFirstAccess:
        combineLatest(nagramMaskSensitiveMediaSignal(), nagramSensitiveMediaBackendSignal())
        |> deliverOnMainQueue
        |> mapToSignal { enabled, backend -> Signal<NagramSensitiveMediaDetector?, NoError> in
            guard enabled else { return .single(nil) }
            switch backend {
            case .apple:
                guard #available(iOS 17.0, *) else { return .single(nil) }
                return Signal { subscriber in
                    let refresh = {
                        let policy = SCSensitivityAnalyzer().analysisPolicy
                        subscriber.putNext(policy == .disabled ? nil : .apple(policy: policy.rawValue))
                    }
                    let observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in refresh() }
                    refresh()
                    return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
                }
            case .coreML:
                return nagramCoreMLModelChanges()
                |> map {
                    guard let configuration = NagramCoreMLModelStore.shared.detectionConfiguration else { return nil }
                    return .coreML(configuration.model, loadFailed: configuration.loadFailed)
                }
            }
        }
        |> distinctUntilChanged
    )
}
