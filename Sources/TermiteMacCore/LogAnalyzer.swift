import Foundation

// MARK: - Highlight & Statistics Models

public struct HighlightMatch: Equatable, Sendable {
    public let range: Range<String.Index>
    public let color: HighlightColorTag
    public let isSearchMatch: Bool

    public init(range: Range<String.Index>, color: HighlightColorTag, isSearchMatch: Bool) {
        self.range = range
        self.color = color
        self.isSearchMatch = isSearchMatch
    }
}

public struct LogStats: Equatable, Sendable {
    public let totalLines: Int
    public let visibleLines: Int
    public let rxBytes: UInt64
    public let txBytes: UInt64
    public let errorCount: Int
    public let warnCount: Int
    public let searchMatchCount: Int

    public init(
        totalLines: Int = 0,
        visibleLines: Int = 0,
        rxBytes: UInt64 = 0,
        txBytes: UInt64 = 0,
        errorCount: Int = 0,
        warnCount: Int = 0,
        searchMatchCount: Int = 0
    ) {
        self.totalLines = totalLines
        self.visibleLines = visibleLines
        self.rxBytes = rxBytes
        self.txBytes = txBytes
        self.errorCount = errorCount
        self.warnCount = warnCount
        self.searchMatchCount = searchMatchCount
    }
}

// MARK: - Log Analyzer

/// High-performance log filtering, search, regex highlighting, formatting, and statistics engine.
public final class LogAnalyzer: @unchecked Sendable {
    private struct RegexCacheKey: Hashable {
        let pattern: String
        let isCaseSensitive: Bool
    }

    private enum CachedRegex {
        case compiled(NSRegularExpression)
        case invalid(String)
    }

    private static let defaultErrorPattern = #"\b(ERR(OR)?|FAIL(ED)?|FATAL|PANIC|FAULT|CRIT(ICAL)?)\b"#
    private static let defaultWarnPattern = #"\b(WARN(ING)?|TIMEOUT|RETRY)\b"#
    private static let maxCacheEntries = 256

    private let lock = NSLock()
    private var regexCache: [RegexCacheKey: CachedRegex] = [:]
    private var _regexError: String?

    public init() {}

    /// Last regex validation error encountered for a search query, or `nil` when valid / non-regex.
    public var regexError: String? {
        lock.lock()
        defer { lock.unlock() }
        return _regexError
    }

    /// Validates a `FilterQuery`'s regex without throwing, updating and returning `regexError`.
    @discardableResult
    public func validateQuery(_ query: FilterQuery) -> String? {
        guard query.isRegex, !query.searchText.isEmpty else {
            setRegexError(nil)
            return nil
        }
        switch cachedRegex(pattern: query.searchText, isCaseSensitive: query.isCaseSensitive) {
        case .compiled:
            setRegexError(nil)
            return nil
        case .invalid(let message):
            setRegexError(message)
            return message
        }
    }

    /// Finds all search match ranges within a `LogEntry`'s `text`.
    public func matchesSearch(_ entry: LogEntry, query: FilterQuery) -> [Range<String.Index>] {
        matchesSearch(in: entry.text, query: query)
    }

    /// Finds all search match ranges within an arbitrary string.
    public func matchesSearch(in text: String, query: FilterQuery) -> [Range<String.Index>] {
        guard !query.searchText.isEmpty else {
            setRegexError(nil)
            return []
        }

        if query.isRegex {
            switch cachedRegex(pattern: query.searchText, isCaseSensitive: query.isCaseSensitive) {
            case .compiled(let regex):
                setRegexError(nil)
                return regexMatches(regex, in: text)
            case .invalid(let message):
                setRegexError(message)
                return []
            }
        } else {
            setRegexError(nil)
            return substringMatches(needle: query.searchText, in: text, isCaseSensitive: query.isCaseSensitive)
        }
    }

    /// Filters log entries according to direction filter and search filter mode (`.highlight`, `.include`, `.exclude`).
    public func filter(entries: [LogEntry], query: FilterQuery) -> [LogEntry] {
        let directions = query.directionFilter

        // Validate / compile search matcher once before looping over tens of thousands of entries.
        let searchPattern = query.searchText
        if searchPattern.isEmpty {
            setRegexError(nil)
            if directions.count == 3 {
                return entries
            }
            return entries.filter { directions.contains($0.direction) }
        }

        var compiledRegex: NSRegularExpression?
        if query.isRegex {
            switch cachedRegex(pattern: searchPattern, isCaseSensitive: query.isCaseSensitive) {
            case .compiled(let regex):
                setRegexError(nil)
                compiledRegex = regex
            case .invalid(let message):
                setRegexError(message)
                compiledRegex = nil
            }
        } else {
            setRegexError(nil)
        }

        if query.mode == .highlight {
            if directions.count == 3 {
                return entries
            }
            return entries.filter { directions.contains($0.direction) }
        }

        let wantMatch = (query.mode == .include)
        let stringOptions: String.CompareOptions = query.isCaseSensitive ? [] : [.caseInsensitive]

        var result: [LogEntry] = []
        result.reserveCapacity(min(entries.count, 1024))

        for entry in entries {
            guard directions.contains(entry.direction) else { continue }

            let searchableText = HexFormatter.stripANSI(entry.text)
            let matched: Bool
            if query.isRegex {
                if let regex = compiledRegex {
                    matched = hasRegexMatch(regex, in: searchableText)
                } else {
                    matched = false
                }
            } else {
                matched = searchableText.range(of: searchPattern, options: stringOptions) != nil
            }

            if matched == wantMatch {
                result.append(entry)
            }
        }

        return result
    }

    /// Computes sorted, non-overlapping highlight matches for a line from active highlight rules and the search query.
    /// Search matches take visual priority over rule highlights, and earlier rules take priority over later rules.
    public func computeHighlights(
        for text: String,
        query: FilterQuery,
        rules: [HighlightRule]
    ) -> [HighlightMatch] {
        guard !text.isEmpty else { return [] }

        struct PrioritizedSpan {
            let range: Range<String.Index>
            let color: HighlightColorTag
            let isSearchMatch: Bool
            let priority: Int // Lower number = higher priority
        }

        var spans: [PrioritizedSpan] = []

        // Priority 0: Search matches
        if !query.searchText.isEmpty {
            let searchRanges = matchesSearch(in: text, query: query)
            for range in searchRanges where !range.isEmpty {
                spans.append(PrioritizedSpan(range: range, color: .yellow, isSearchMatch: true, priority: 0))
            }
        }

        // Priority 1...N: Enabled highlight rules in declaration order
        for (ruleIndex, rule) in rules.enumerated() where rule.isEnabled && !rule.pattern.isEmpty {
            let ranges: [Range<String.Index>]
            if rule.isRegex {
                switch cachedRegex(pattern: rule.pattern, isCaseSensitive: rule.isCaseSensitive) {
                case .compiled(let regex):
                    ranges = regexMatches(regex, in: text)
                case .invalid:
                    ranges = []
                }
            } else {
                ranges = substringMatches(needle: rule.pattern, in: text, isCaseSensitive: rule.isCaseSensitive)
            }

            for range in ranges where !range.isEmpty {
                spans.append(
                    PrioritizedSpan(
                        range: range,
                        color: rule.color,
                        isSearchMatch: false,
                        priority: ruleIndex + 1
                    )
                )
            }
        }

        guard !spans.isEmpty else { return [] }

        // Fast path when there is only one match.
        if spans.count == 1 {
            let s = spans[0]
            return [HighlightMatch(range: s.range, color: s.color, isSearchMatch: s.isSearchMatch)]
        }

        // Collect all unique boundary points to resolve overlaps deterministically in priority order.
        var boundaries: [String.Index] = []
        boundaries.reserveCapacity(spans.count * 2)
        for span in spans {
            boundaries.append(span.range.lowerBound)
            boundaries.append(span.range.upperBound)
        }
        boundaries.sort()

        // Deduplicate sorted boundaries
        var uniqueBoundaries: [String.Index] = []
        uniqueBoundaries.reserveCapacity(boundaries.count)
        for idx in boundaries {
            if uniqueBoundaries.last != idx {
                uniqueBoundaries.append(idx)
            }
        }

        var resolved: [HighlightMatch] = []
        resolved.reserveCapacity(uniqueBoundaries.count)

        for i in 0..<(uniqueBoundaries.count - 1) {
            let start = uniqueBoundaries[i]
            let end = uniqueBoundaries[i + 1]
            guard start < end else { continue }

            var best: PrioritizedSpan?
            for span in spans {
                if span.range.lowerBound <= start && span.range.upperBound >= end {
                    if let currentBest = best {
                        if span.priority < currentBest.priority {
                            best = span
                        }
                    } else {
                        best = span
                    }
                }
            }

            if let winner = best {
                // Merge adjacent segments with identical color and search flag.
                if let last = resolved.last,
                   last.range.upperBound == start,
                   last.color == winner.color,
                   last.isSearchMatch == winner.isSearchMatch {
                    resolved[resolved.count - 1] = HighlightMatch(
                        range: last.range.lowerBound..<end,
                        color: winner.color,
                        isSearchMatch: winner.isSearchMatch
                    )
                } else {
                    resolved.append(
                        HighlightMatch(
                            range: start..<end,
                            color: winner.color,
                            isSearchMatch: winner.isSearchMatch
                        )
                    )
                }
            }
        }

        return resolved
    }

    /// Computes live log statistics across all entries and visible filtered entries.
    public func computeStats(
        allEntries: [LogEntry],
        visibleEntries: [LogEntry],
        query: FilterQuery,
        rules: [HighlightRule],
        rxBytes: UInt64,
        txBytes: UInt64
    ) -> LogStats {
        let errorMatcher = resolveStatRule(
            from: rules,
            labelKeywords: ["ERR", "FAIL", "FATAL", "PANIC", "CRIT"],
            fallbackColor: .red,
            defaultPattern: Self.defaultErrorPattern
        )
        let warnMatcher = resolveStatRule(
            from: rules,
            labelKeywords: ["WARN", "TIMEOUT", "RETRY"],
            fallbackColor: .orange,
            defaultPattern: Self.defaultWarnPattern
        )

        var errorCount = 0
        var warnCount = 0

        for entry in allEntries {
            let clean = HexFormatter.stripANSI(entry.text)
            if matchesStatMatcher(errorMatcher, in: clean) {
                errorCount += 1
            }
            if matchesStatMatcher(warnMatcher, in: clean) {
                warnCount += 1
            }
        }

        var searchMatchCount = 0
        if !query.searchText.isEmpty {
            if query.isRegex {
                if case .compiled(let regex) = cachedRegex(pattern: query.searchText, isCaseSensitive: query.isCaseSensitive) {
                    setRegexError(nil)
                    for entry in visibleEntries {
                        let clean = HexFormatter.stripANSI(entry.text)
                        searchMatchCount += countRegexMatches(regex, in: clean)
                    }
                } else if case .invalid(let msg) = cachedRegex(pattern: query.searchText, isCaseSensitive: query.isCaseSensitive) {
                    setRegexError(msg)
                }
            } else {
                setRegexError(nil)
                for entry in visibleEntries {
                    let clean = HexFormatter.stripANSI(entry.text)
                    searchMatchCount += substringMatches(
                        needle: query.searchText,
                        in: clean,
                        isCaseSensitive: query.isCaseSensitive
                    ).count
                }
            }
        } else {
            setRegexError(nil)
        }

        return LogStats(
            totalLines: allEntries.count,
            visibleLines: visibleEntries.count,
            rxBytes: rxBytes,
            txBytes: txBytes,
            errorCount: errorCount,
            warnCount: warnCount,
            searchMatchCount: searchMatchCount
        )
    }

    /// Formats a `LogEntry` for display according to the chosen `DisplayMode`, timestamp option, and ANSI stripping.
    public func formatEntryText(
        _ entry: LogEntry,
        displayMode: DisplayMode,
        showTimestamps: Bool,
        stripAnsi: Bool
    ) -> String {
        let body: String
        switch displayMode {
        case .text:
            body = stripAnsi ? HexFormatter.stripANSI(entry.text) : entry.text
        case .hex:
            body = HexFormatter.formatHexBytes(entry.rawBytes)
        case .split:
            body = HexFormatter.formatHexDump(entry.rawBytes)
        }

        guard showTimestamps else { return body }
        return "[\(Self.formatTimestamp(entry.timestamp))] \(body)"
    }

    /// Fast, thread-safe `HH:mm:ss.SSS` timestamp formatter using `localtime_r` (no `DateFormatter` allocation overhead).
    public static func formatTimestamp(_ date: Date) -> String {
        let interval = date.timeIntervalSince1970
        var wholeSeconds = floor(interval)
        var millis = Int(((interval - wholeSeconds) * 1000.0).rounded())
        if millis >= 1000 {
            wholeSeconds += 1
            millis = 0
        } else if millis < 0 {
            millis = 0
        }

        var rawTime = time_t(wholeSeconds)
        var tmValue = tm()
        localtime_r(&rawTime, &tmValue)

        let hour = Int(tmValue.tm_hour)
        let minute = Int(tmValue.tm_min)
        let second = Int(tmValue.tm_sec)

        let zero: UInt8 = 0x30
        let bytes: [UInt8] = [
            zero + UInt8((hour / 10) % 10),
            zero + UInt8(hour % 10),
            0x3A, // ':'
            zero + UInt8((minute / 10) % 10),
            zero + UInt8(minute % 10),
            0x3A, // ':'
            zero + UInt8((second / 10) % 10),
            zero + UInt8(second % 10),
            0x2E, // '.'
            zero + UInt8((millis / 100) % 10),
            zero + UInt8((millis / 10) % 10),
            zero + UInt8(millis % 10)
        ]
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Clears the compiled regex cache.
    public func clearCache() {
        lock.lock()
        defer { lock.unlock() }
        regexCache.removeAll()
    }

    // MARK: - Private Helpers

    private enum StatMatcher {
        case regex(NSRegularExpression)
        case substring(String, isCaseSensitive: Bool)
        case none
    }

    private func resolveStatRule(
        from rules: [HighlightRule],
        labelKeywords: [String],
        fallbackColor: HighlightColorTag,
        defaultPattern: String
    ) -> StatMatcher {
        let enabledRules = rules.filter { $0.isEnabled && !$0.pattern.isEmpty }
        let matchedRule = enabledRules.first { rule in
            let upper = rule.label.uppercased()
            return labelKeywords.contains { upper.contains($0) }
        } ?? enabledRules.first { $0.color == fallbackColor }

        if let rule = matchedRule {
            if rule.isRegex {
                if case .compiled(let regex) = cachedRegex(pattern: rule.pattern, isCaseSensitive: rule.isCaseSensitive) {
                    return .regex(regex)
                }
                return .none
            } else {
                return .substring(rule.pattern, isCaseSensitive: rule.isCaseSensitive)
            }
        }

        if case .compiled(let regex) = cachedRegex(pattern: defaultPattern, isCaseSensitive: false) {
            return .regex(regex)
        }
        return .none
    }

    private func matchesStatMatcher(_ matcher: StatMatcher, in text: String) -> Bool {
        switch matcher {
        case .regex(let regex):
            return hasRegexMatch(regex, in: text)
        case .substring(let needle, let isCaseSensitive):
            let opts: String.CompareOptions = isCaseSensitive ? [] : [.caseInsensitive]
            return text.range(of: needle, options: opts) != nil
        case .none:
            return false
        }
    }

    private func setRegexError(_ message: String?) {
        lock.lock()
        _regexError = message
        lock.unlock()
    }

    private func cachedRegex(pattern: String, isCaseSensitive: Bool) -> CachedRegex {
        let key = RegexCacheKey(pattern: pattern, isCaseSensitive: isCaseSensitive)
        lock.lock()
        if let existing = regexCache[key] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let options: NSRegularExpression.Options = isCaseSensitive ? [] : [.caseInsensitive]
        let compiled: CachedRegex
        do {
            let regex = try NSRegularExpression(pattern: pattern, options: options)
            compiled = .compiled(regex)
        } catch {
            compiled = .invalid(error.localizedDescription)
        }

        lock.lock()
        if regexCache.count >= Self.maxCacheEntries {
            regexCache.removeAll(keepingCapacity: true)
        }
        regexCache[key] = compiled
        lock.unlock()
        return compiled
    }

    private func regexMatches(_ regex: NSRegularExpression, in text: String) -> [Range<String.Index>] {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard nsRange.length > 0 else { return [] }
        let matches = regex.matches(in: text, options: [], range: nsRange)
        guard !matches.isEmpty else { return [] }

        var ranges: [Range<String.Index>] = []
        ranges.reserveCapacity(matches.count)
        for match in matches {
            guard match.range.length > 0, let range = Range(match.range, in: text) else { continue }
            ranges.append(range)
        }
        return ranges
    }

    private func hasRegexMatch(_ regex: NSRegularExpression, in text: String) -> Bool {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard nsRange.length > 0 else { return false }
        return regex.firstMatch(in: text, options: [], range: nsRange) != nil
    }

    private func countRegexMatches(_ regex: NSRegularExpression, in text: String) -> Int {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard nsRange.length > 0 else { return 0 }
        return regex.numberOfMatches(in: text, options: [], range: nsRange)
    }

    private func substringMatches(
        needle: String,
        in text: String,
        isCaseSensitive: Bool
    ) -> [Range<String.Index>] {
        guard !needle.isEmpty, !text.isEmpty else { return [] }
        let options: String.CompareOptions = isCaseSensitive ? [] : [.caseInsensitive]
        var ranges: [Range<String.Index>] = []
        var searchStart = text.startIndex

        while searchStart < text.endIndex,
              let range = text.range(of: needle, options: options, range: searchStart..<text.endIndex) {
            ranges.append(range)
            if range.upperBound > searchStart {
                searchStart = range.upperBound
            } else {
                searchStart = text.index(after: searchStart)
            }
        }
        return ranges
    }
}
