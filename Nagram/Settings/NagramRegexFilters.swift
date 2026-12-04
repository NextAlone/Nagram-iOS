import Foundation

public extension Notification.Name {
    static let nagramRegexFiltersDidChange = Notification.Name("NagramRegexFiltersDidChange")
}

public enum NagramRegexFilterAction: String, Codable, Equatable {
    case mask
    case maskMessage
    case replace
    case hide

    public static var allCases: [NagramRegexFilterAction] {
        return [.mask, .maskMessage, .replace, .hide]
    }
}

public enum NagramRegexFilterResult: Equatable {
    case visible(text: String, spoilerRanges: [Range<Int>])
    case contentHidden
    case hidden
}

public enum NagramRegexFilterPatternValidation: Equatable {
    case valid
    case empty
    case invalid(String)

    public var isValid: Bool {
        if case .valid = self {
            return true
        }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .valid:
            return nil
        case .empty:
            return nil
        case let .invalid(reason):
            return reason
        }
    }
}

public struct NagramRegexFilterRule: Codable, Equatable {
    public var id: String
    public var title: String
    public var pattern: String
    public var isEnabled: Bool
    public var action: NagramRegexFilterAction
    public var replacement: String
    public var authorPeerId: Int64?
    /// 只在这些聊天生效；空 = 所有聊天（旧规则没有此字段，按所有聊天处理）
    public var peerIds: [Int64]

    public init(id: String = UUID().uuidString, title: String, pattern: String, isEnabled: Bool = true, action: NagramRegexFilterAction = .hide, replacement: String = "", authorPeerId: Int64? = nil, peerIds: [Int64] = []) {
        self.id = id
        self.title = title
        self.pattern = pattern
        self.isEnabled = isEnabled
        self.action = action
        self.replacement = replacement
        self.authorPeerId = authorPeerId
        self.peerIds = peerIds
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case pattern
        case isEnabled
        case action
        case replacement
        case authorPeerId
        case peerIds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.pattern = try container.decode(String.self, forKey: .pattern)
        self.isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        self.action = try container.decodeIfPresent(NagramRegexFilterAction.self, forKey: .action) ?? .hide
        self.replacement = try container.decodeIfPresent(String.self, forKey: .replacement) ?? ""
        self.authorPeerId = try container.decodeIfPresent(Int64.self, forKey: .authorPeerId)
        self.peerIds = try container.decodeIfPresent([Int64].self, forKey: .peerIds) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.id, forKey: .id)
        try container.encode(self.title, forKey: .title)
        try container.encode(self.pattern, forKey: .pattern)
        try container.encode(self.isEnabled, forKey: .isEnabled)
        try container.encode(self.action, forKey: .action)
        try container.encode(self.replacement, forKey: .replacement)
        try container.encodeIfPresent(self.authorPeerId, forKey: .authorPeerId)
        if !self.peerIds.isEmpty {
            try container.encode(self.peerIds, forKey: .peerIds)
        }
    }

    public func applies(toPeerId peerId: Int64?) -> Bool {
        if self.peerIds.isEmpty {
            return true
        }
        guard let peerId else {
            return false
        }
        return self.peerIds.contains(peerId)
    }

    public var displayTitle: String {
        let trimmedTitle = self.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        if let authorPeerId = self.authorPeerId {
            return "User ID \(authorPeerId)"
        }
        return self.pattern
    }

    public static func isValidPattern(_ pattern: String) -> Bool {
        return self.validatePattern(pattern).isValid
    }

    public static func validatePattern(_ pattern: String) -> NagramRegexFilterPatternValidation {
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else {
            return .empty
        }
        do {
            _ = try NSRegularExpression(pattern: trimmedPattern, options: [])
            return .valid
        } catch {
            return .invalid((error as NSError).localizedDescription)
        }
    }

    public static func matches(text: String, rules: [NagramRegexFilterRule], peerId: Int64?, authorPeerId: Int64? = nil, isOutgoing: Bool = false) -> Bool {
        guard NagramSettings.shared.isRegexFilteringEnabled(peerId: peerId, isOutgoing: isOutgoing) else {
            return false
        }
        return NagramRegexFilterMatcher(rules: rules, peerId: peerId).matches(text, authorPeerId: authorPeerId)
    }
}

private final class NagramRegexFilterResultCache {
    private let limit: Int
    private var values: [String: NagramRegexFilterResult] = [:]
    private var keys: [String] = []
    private let lock = NSLock()

    init(limit: Int) {
        self.limit = limit
    }

    func get(_ key: String) -> NagramRegexFilterResult? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.values[key]
    }

    func set(_ value: NagramRegexFilterResult, for key: String) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if self.values[key] == nil {
            self.keys.append(key)
        }
        self.values[key] = value
        while self.keys.count > self.limit {
            let removedKey = self.keys.removeFirst()
            self.values.removeValue(forKey: removedKey)
        }
    }
}

public struct NagramRegexFilterMatcher {
    private struct CompiledRule {
        let expression: NSRegularExpression?
        let action: NagramRegexFilterAction
        let authorPeerId: Int64?
    }

    private let rules: [CompiledRule]
    private let resultCache = NagramRegexFilterResultCache(limit: 512)

    /// `peerId` 决定只对某些聊天生效的规则是否参与；nil 时只用对所有聊天生效的规则。
    public init(rules: [NagramRegexFilterRule], peerId: Int64? = nil) {
        self.rules = rules.compactMap { rule -> CompiledRule? in
            guard rule.isEnabled, rule.applies(toPeerId: peerId) else {
                return nil
            }
            if let authorPeerId = rule.authorPeerId {
                return CompiledRule(expression: nil, action: .hide, authorPeerId: authorPeerId)
            }
            let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty, let expression = try? NSRegularExpression(pattern: pattern, options: []) else {
                return nil
            }
            return CompiledRule(expression: expression, action: rule.action, authorPeerId: nil)
        }
    }

    public var isEmpty: Bool {
        return self.rules.isEmpty
    }

    /// The same for one chat until its rules change: the matcher cache builds new matchers only for new rules.
    public var identity: ObjectIdentifier {
        return ObjectIdentifier(self.resultCache)
    }

    public func apply(to text: String, authorPeerId: Int64? = nil) -> NagramRegexFilterResult {
        guard !self.rules.isEmpty else {
            return .visible(text: text, spoilerRanges: [])
        }
        let shouldCache = text.utf16.count <= 4096
        let cacheKey = "\(authorPeerId.map(String.init) ?? "")\u{1f}\(text)"
        if shouldCache, let cachedResult = self.resultCache.get(cacheKey) {
            return cachedResult
        }
        let result = self.applyUncached(to: text, authorPeerId: authorPeerId)
        if shouldCache {
            self.resultCache.set(result, for: cacheKey)
        }
        return result
    }

    private func applyUncached(to text: String, authorPeerId: Int64?) -> NagramRegexFilterResult {
        let currentText = text
        var spoilerRanges: [Range<Int>] = []
        var hasContentHidden = false
        let matchRange = NSRange(location: 0, length: (currentText as NSString).length)
        for rule in self.rules {
            if let ruleAuthorPeerId = rule.authorPeerId {
                if ruleAuthorPeerId == authorPeerId {
                    return .hidden
                }
                continue
            }
            guard let expression = rule.expression else {
                continue
            }
            guard !currentText.isEmpty else {
                continue
            }
            guard expression.firstMatch(in: currentText, options: [], range: matchRange) != nil else {
                continue
            }
            switch rule.action {
            case .hide:
                return .hidden
            case .mask:
                let matches = expression.matches(in: currentText, options: [], range: matchRange)
                for match in matches where match.range.length > 0 {
                    spoilerRanges.append(match.range.location ..< (match.range.location + match.range.length))
                }
            case .maskMessage:
                if matchRange.length > 0 {
                    spoilerRanges.append(0 ..< matchRange.length)
                }
            case .replace:
                hasContentHidden = true
            }
        }
        if hasContentHidden {
            return .contentHidden
        }
        return .visible(text: currentText, spoilerRanges: spoilerRanges)
    }

    public func isHidden(text: String, authorPeerId: Int64? = nil) -> Bool {
        if case .hidden = self.apply(to: text, authorPeerId: authorPeerId) {
            return true
        }
        return false
    }

    public func matches(_ text: String, authorPeerId: Int64? = nil) -> Bool {
        return self.isHidden(text: text, authorPeerId: authorPeerId)
    }
}

private let nagramRegexFilterRulesKey = "nagram.regexFilters.rules"
private let nagramRegexFilterDisabledPeerIdsKey = "nagram.regexFilters.disabledPeerIds"
// Chats turned on one by one while filtering is off everywhere else.
private let nagramRegexFilterEnabledPeerIdsKey = "nagram.regexFilters.enabledPeerIds"
private let nagramRegexFiltersEnabledKey = "nagram.regexFilters.isEnabled"
private let nagramRegexFiltersFilterOutgoingKey = "nagram.regexFilters.filterOutgoing"

// NotificationService 与主 App 不共享 standard defaults，屏蔽规则额外镜像到现有 App Group。
private let nagramRegexFilterSharedDefaults: UserDefaults? = {
    guard !NagramDemoMode.isEnabled else {
        return nil
    }
    guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
        return nil
    }
    let extensionSuffix = ".NotificationService"
    let baseBundleIdentifier = bundleIdentifier.hasSuffix(extensionSuffix) ? String(bundleIdentifier.dropLast(extensionSuffix.count)) : bundleIdentifier
    return UserDefaults(suiteName: "group.\(baseBundleIdentifier)")
}()

private let nagramRegexFilterDefaults: UserDefaults = {
    let standardDefaults = NagramDemoMode.userDefaults
    guard Bundle.main.bundleIdentifier?.hasSuffix(".NotificationService") != true else {
        return nagramRegexFilterSharedDefaults ?? standardDefaults
    }
    if let sharedDefaults = nagramRegexFilterSharedDefaults {
        for key in [nagramRegexFilterRulesKey, nagramRegexFilterDisabledPeerIdsKey, nagramRegexFilterEnabledPeerIdsKey, nagramRegexFiltersEnabledKey, nagramRegexFiltersFilterOutgoingKey] {
            if let value = standardDefaults.object(forKey: key) {
                sharedDefaults.set(value, forKey: key)
            } else {
                sharedDefaults.removeObject(forKey: key)
            }
        }
    }
    return standardDefaults
}()

private func nagramMirrorRegexFilterValue(_ value: Any?, forKey key: String) {
    guard let sharedDefaults = nagramRegexFilterSharedDefaults else {
        return
    }
    if let value {
        sharedDefaults.set(value, forKey: key)
    } else {
        sharedDefaults.removeObject(forKey: key)
    }
}

/// Looked up for every chat of every chat list update and every message, so it is keyed on the stored rules' bytes:
/// a hit is one byte comparison. Decoding the JSON and comparing the decoded rules on each lookup was enough work,
/// with many chats and rules, for the system to kill the app while the chat list was updating (13.0 crash log).
private final class NagramRegexFilterMatcherCache {
    private var hasValue = false
    private var rulesData: Data?
    private var rules: [NagramRegexFilterRule] = []
    /// Chats named by a rule that applies only to some chats; every other chat shares `sharedMatcher`.
    private var scopedPeerIds = Set<Int64>()
    private var sharedMatcher: NagramRegexFilterMatcher?
    private var scopedMatchers: [Int64: NagramRegexFilterMatcher?] = [:]
    private let lock = NSLock()

    func matcher(forRulesData rulesData: Data?, peerId: Int64?) -> NagramRegexFilterMatcher? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if !(self.hasValue && self.rulesData == rulesData) {
            self.rules = nagramDecodeRegexFilterRules(rulesData)
            self.scopedPeerIds = Set(self.rules.filter(\.isEnabled).flatMap(\.peerIds))
            let sharedMatcher = NagramRegexFilterMatcher(rules: self.rules, peerId: nil)
            self.sharedMatcher = sharedMatcher.isEmpty ? nil : sharedMatcher
            self.scopedMatchers = [:]
            self.hasValue = true
            self.rulesData = rulesData
        }
        guard let peerId, self.scopedPeerIds.contains(peerId) else {
            return self.sharedMatcher
        }
        if let cached = self.scopedMatchers[peerId] {
            return cached
        }
        let matcher = NagramRegexFilterMatcher(rules: self.rules, peerId: peerId)
        let result: NagramRegexFilterMatcher? = matcher.isEmpty ? nil : matcher
        self.scopedMatchers[peerId] = result
        return result
    }

    func invalidate() {
        self.lock.lock()
        self.hasValue = false
        self.rulesData = nil
        self.rules = []
        self.scopedPeerIds = []
        self.sharedMatcher = nil
        self.scopedMatchers = [:]
        self.lock.unlock()
    }
}

private func nagramDecodeRegexFilterRules(_ data: Data?) -> [NagramRegexFilterRule] {
    guard let data, let rules = try? JSONDecoder().decode([NagramRegexFilterRule].self, from: data) else {
        return []
    }
    return rules
}

private let nagramRegexFilterMatcherCache = NagramRegexFilterMatcherCache()

public extension NagramSettings {
    var regexFiltersEnabled: Bool {
        get {
            guard nagramRegexFilterDefaults.object(forKey: nagramRegexFiltersEnabledKey) != nil else {
                return true
            }
            return nagramRegexFilterDefaults.bool(forKey: nagramRegexFiltersEnabledKey)
        }
        set {
            guard self.regexFiltersEnabled != newValue else {
                return
            }
            if newValue {
                NagramDemoMode.userDefaults.removeObject(forKey: nagramRegexFiltersEnabledKey)
                nagramMirrorRegexFilterValue(nil, forKey: nagramRegexFiltersEnabledKey)
            } else {
                NagramDemoMode.userDefaults.set(false, forKey: nagramRegexFiltersEnabledKey)
                nagramMirrorRegexFilterValue(false, forKey: nagramRegexFiltersEnabledKey)
            }
            self.notifyRegexFiltersChanged()
        }
    }

    var regexFiltersFilterOutgoing: Bool {
        get {
            guard nagramRegexFilterDefaults.object(forKey: nagramRegexFiltersFilterOutgoingKey) != nil else {
                return true
            }
            return nagramRegexFilterDefaults.bool(forKey: nagramRegexFiltersFilterOutgoingKey)
        }
        set {
            guard self.regexFiltersFilterOutgoing != newValue else {
                return
            }
            if newValue {
                NagramDemoMode.userDefaults.removeObject(forKey: nagramRegexFiltersFilterOutgoingKey)
                nagramMirrorRegexFilterValue(nil, forKey: nagramRegexFiltersFilterOutgoingKey)
            } else {
                NagramDemoMode.userDefaults.set(false, forKey: nagramRegexFiltersFilterOutgoingKey)
                nagramMirrorRegexFilterValue(false, forKey: nagramRegexFiltersFilterOutgoingKey)
            }
            self.notifyRegexFiltersChanged()
        }
    }

    var regexFilterRules: [NagramRegexFilterRule] {
        get {
            return nagramDecodeRegexFilterRules(nagramRegexFilterDefaults.data(forKey: nagramRegexFilterRulesKey))
        }
        set {
            if newValue.isEmpty {
                NagramSettingsCloudSync.shared.removeObject(forKey: nagramRegexFilterRulesKey)
                nagramMirrorRegexFilterValue(nil, forKey: nagramRegexFilterRulesKey)
            } else if let data = try? JSONEncoder().encode(newValue) {
                NagramSettingsCloudSync.shared.set(data, forKey: nagramRegexFilterRulesKey)
                nagramMirrorRegexFilterValue(data, forKey: nagramRegexFilterRulesKey)
            }
            self.notifyRegexFiltersChanged()
        }
    }

    func upsertRegexFilterRule(_ rule: NagramRegexFilterRule) {
        var rules = self.regexFilterRules
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
        self.regexFilterRules = rules
    }

    func removeRegexFilterRule(id: String) {
        var rules = self.regexFilterRules
        rules.removeAll(where: { $0.id == id })
        self.regexFilterRules = rules
    }

    func setRegexFilterRuleEnabled(id: String, enabled: Bool) {
        var rules = self.regexFilterRules
        guard let index = rules.firstIndex(where: { $0.id == id }) else {
            return
        }
        rules[index].isEnabled = enabled
        self.regexFilterRules = rules
    }

    /// With filtering on, every chat filters except those turned off one by one; with it off, only the chats
    /// turned on one by one filter. A chat list or notification lookup without a peer follows the global switch.
    func isRegexFilteringEnabled(peerId: Int64?, isOutgoing: Bool = false) -> Bool {
        if isOutgoing && !self.regexFiltersFilterOutgoing {
            return false
        }
        guard let peerId else {
            return self.regexFiltersEnabled
        }
        if self.regexFiltersEnabled {
            return !self.regexFilterDisabledPeerIds.contains(peerId)
        } else {
            return self.regexFilterEnabledPeerIds.contains(peerId)
        }
    }

    func setRegexFilteringEnabled(_ enabled: Bool, peerId: Int64) {
        guard self.isRegexFilteringEnabled(peerId: peerId) != enabled else {
            return
        }
        if self.regexFiltersEnabled {
            var disabledPeerIds = self.regexFilterDisabledPeerIds
            if enabled {
                disabledPeerIds.remove(peerId)
            } else {
                disabledPeerIds.insert(peerId)
            }
            self.regexFilterDisabledPeerIds = disabledPeerIds
        } else {
            var enabledPeerIds = self.regexFilterEnabledPeerIds
            if enabled {
                enabledPeerIds.insert(peerId)
            } else {
                enabledPeerIds.remove(peerId)
            }
            self.regexFilterEnabledPeerIds = enabledPeerIds
        }
        self.notifyRegexFiltersChanged()
    }

    func regexFilterMatcher(peerId: Int64?, isOutgoing: Bool = false) -> NagramRegexFilterMatcher? {
        guard self.isRegexFilteringEnabled(peerId: peerId, isOutgoing: isOutgoing) else {
            return nil
        }
        return nagramRegexFilterMatcherCache.matcher(forRulesData: nagramRegexFilterDefaults.data(forKey: nagramRegexFilterRulesKey), peerId: peerId)
    }
}

private extension NagramSettings {
    var regexFilterDisabledPeerIds: Set<Int64> {
        get {
            return self.regexFilterPeerIds(forKey: nagramRegexFilterDisabledPeerIdsKey)
        }
        set {
            self.setRegexFilterPeerIds(newValue, forKey: nagramRegexFilterDisabledPeerIdsKey)
        }
    }

    var regexFilterEnabledPeerIds: Set<Int64> {
        get {
            return self.regexFilterPeerIds(forKey: nagramRegexFilterEnabledPeerIdsKey)
        }
        set {
            self.setRegexFilterPeerIds(newValue, forKey: nagramRegexFilterEnabledPeerIdsKey)
        }
    }

    func regexFilterPeerIds(forKey key: String) -> Set<Int64> {
        let values = nagramRegexFilterDefaults.stringArray(forKey: key) ?? []
        return Set(values.compactMap(Int64.init))
    }

    func setRegexFilterPeerIds(_ peerIds: Set<Int64>, forKey key: String) {
        if peerIds.isEmpty {
            NagramSettingsCloudSync.shared.removeObject(forKey: key)
            nagramMirrorRegexFilterValue(nil, forKey: key)
        } else {
            let values = peerIds.map { String($0) }.sorted()
            NagramSettingsCloudSync.shared.set(values, forKey: key)
            nagramMirrorRegexFilterValue(values, forKey: key)
        }
    }

    func notifyRegexFiltersChanged() {
        nagramRegexFilterMatcherCache.invalidate()
        NotificationCenter.default.post(name: .nagramRegexFiltersDidChange, object: self)
    }
}
