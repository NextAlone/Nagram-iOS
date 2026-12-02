import CoreGraphics
import CoreML
import Foundation
import Vision

enum NagramCoreMLAnalysisFailure: Error {
    case modelUnavailable
    case invalidMedia
    case predictionFailed
}

actor NagramCoreMLSensitiveMediaAnalyzer {
    // Change the resource name when its weights, labels or preprocessing change
    // so previous verdicts cannot be reused for a different classifier.
    static let modelIdentifier = "NagramNSFWClassifierV1"
    static let bundledModelURL = Bundle.main.url(forResource: modelIdentifier, withExtension: "mlmodelc")

    struct Classifier {
        let model: VNCoreMLModel
        let labels: [String]
        private let labelSet: Set<String>
        let reportsProbabilities: Bool

        init?(at url: URL) {
            guard let model = try? MLModel(contentsOf: url, configuration: MLModelConfiguration()) else { return nil }
            let description = model.modelDescription
            guard description.inputDescriptionsByName.count == 1,
                  description.inputDescriptionsByName.values.first?.type == .image,
                  let predicted = description.predictedFeatureName,
                  let type = description.outputDescriptionsByName[predicted]?.type else { return nil }
            let labels: [String]
            if type == .string, let names = description.classLabels as? [String] {
                labels = names
            } else if type == .int64, let numbers = description.classLabels as? [NSNumber] {
                labels = numbers.map(\.stringValue)
            } else {
                return nil
            }
            let labelSet = Set(labels)
            guard !labels.isEmpty, labelSet.count == labels.count,
                  labels.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  let vision = try? VNCoreMLModel(for: model) else { return nil }
            self.model = vision
            self.labels = labels
            self.labelSet = labelSet
            self.reportsProbabilities = description.predictedProbabilitiesName.flatMap { description.outputDescriptionsByName[$0]?.type } == .dictionary
        }

        func scores(from request: VNCoreMLRequest) -> [String: Float]? {
            guard let observations = request.results as? [VNClassificationObservation], !observations.isEmpty else { return nil }
            var scores: [String: Float] = [:]
            for item in observations {
                guard labelSet.contains(item.identifier), item.confidence.isFinite,
                      scores.updateValue(item.confidence, forKey: item.identifier) == nil else { return nil }
            }
            return scores
        }

        func canClassifyImages() -> Bool {
            guard let image = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage() else { return false }
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFit
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return false }
            return scores(from: request) != nil
        }
    }

    private let modelURL: URL
    // An in-flight scan may outlive a model replacement and Core ML can read weights lazily.
    private let keepAlive: AnyObject?
    private let selectedLabels: Set<String>
    private let reportLoadFailure: @Sendable (Bool) -> Void
    private var cachedClassifier: Classifier?
    private var failedLoad: (retryAfter: TimeInterval, fileWasMissing: Bool)?

    init(modelURL: URL, selectedLabels: Set<String>, classifier: Classifier? = nil, keepAlive: AnyObject? = nil,
         reportLoadFailure: @escaping @Sendable (Bool) -> Void = { _ in }) {
        self.modelURL = modelURL
        self.keepAlive = keepAlive
        self.selectedLabels = selectedLabels
        self.cachedClassifier = classifier
        self.reportLoadFailure = reportLoadFailure
    }

    private func loadClassifier(refreshFromDisk: Bool = false) -> Classifier? {
        if !refreshFromDisk {
            if let cachedClassifier { return cachedClassifier }
            if let failedLoad, ProcessInfo.processInfo.systemUptime < failedLoad.retryAfter,
               !failedLoad.fileWasMissing || !FileManager.default.fileExists(atPath: modelURL.path) {
                return nil
            }
        }
        let verifyPrediction = refreshFromDisk || failedLoad != nil
        if let classifier = Classifier(at: modelURL), !verifyPrediction || classifier.canClassifyImages() {
            cachedClassifier = classifier
            failedLoad = nil
            reportLoadFailure(false)
        } else {
            cachedClassifier = nil
            // A broken model can otherwise be loaded once for every visible thumbnail.
            // Retry immediately if a missing model reappears or Settings requests a check.
            failedLoad = (ProcessInfo.processInfo.systemUptime + 30, !FileManager.default.fileExists(atPath: modelURL.path))
            reportLoadFailure(true)
        }
        return cachedClassifier
    }

    func prepareForAnalysis(refreshFromDisk: Bool = false) -> Bool {
        loadClassifier(refreshFromDisk: refreshFromDisk) != nil
    }

    func analyzeImage(_ image: CGImage) async throws -> Bool? {
        // Cached video frames and decoded thumbnails already have their transform applied.
        return try await classify(VNImageRequestHandler(cgImage: image, orientation: .up))
    }

    func analyzeImage(at url: URL) async throws -> Bool? {
        guard url.isFileURL else { throw NagramCoreMLAnalysisFailure.invalidMedia }
        return try await classify(VNImageRequestHandler(url: url))
    }

    private func classify(_ handler: VNImageRequestHandler) async throws -> Bool? {
        try Task.checkCancellation()
        guard let classifier = loadClassifier() else { throw NagramCoreMLAnalysisFailure.modelUnavailable }
        let request = VNCoreMLRequest(model: classifier.model)
        request.imageCropAndScaleOption = .scaleFit
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do {
                try handler.perform([request])
            } catch {
                try Task.checkCancellation()
                throw NagramCoreMLAnalysisFailure.predictionFailed
            }
            try Task.checkCancellation()
            guard let scores = classifier.scores(from: request) else { throw NagramCoreMLAnalysisFailure.predictionFailed }
            return nagramCoreMLVerdict(scores: scores, selectedLabels: selectedLabels,
                hasCompleteProbabilities: classifier.reportsProbabilities && scores.count == classifier.labels.count)
        } onCancel: {
            request.cancel()
        }
    }
}
