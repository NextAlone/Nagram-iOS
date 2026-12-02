// Vision forwards the model's confidence values unchanged. Only sum scores when
// the model supplies probabilities for every class and they form a distribution.
func nagramCoreMLVerdict(scores: [String: Float], selectedLabels: Set<String>, hasCompleteProbabilities: Bool) -> Bool? {
    guard let highest = scores.values.max(), scores.values.allSatisfy(\.isFinite) else { return nil }
    if hasCompleteProbabilities, scores.values.allSatisfy({ (0 ... 1).contains($0) }) {
        var total = 0.0
        var selected = 0.0
        for (label, score) in scores {
            total += Double(score)
            if selectedLabels.contains(label) { selected += Double(score) }
        }
        if abs(total - 1) <= 0.0001, Float(selected) >= 0.5 { return true }
    }

    var result: Bool?
    for (label, score) in scores where score == highest {
        let masked = selectedLabels.contains(label)
        if let result, result != masked { return nil }
        result = masked
    }
    return result
}
