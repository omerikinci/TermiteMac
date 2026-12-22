import Foundation

// MARK: - Command Autocomplete Suggestion

/// An inline autocomplete suggestion derived from previously sent commands and learned words.
public struct CommandSuggestion: Equatable, Sendable {
    /// Full replacement text when the user accepts the completion.
    public let fullText: String
    /// Remaining characters to display as inline ghost text after the user's current input.
    public let ghostSuffix: String

    public init(fullText: String, ghostSuffix: String) {
        self.fullText = fullText
        self.ghostSuffix = ghostSuffix
    }
}

// MARK: - Command History

/// Classic terminal command history with deduplication, draft preservation during Up/Down navigation,
/// inline command/word learning autocomplete, and JSON persistence to `UserDefaults` or disk.
public final class CommandHistory: @unchecked Sendable {
    public let maxCount: Int

    private let lock = NSLock()
    private var entries: [String] = []
    private var cursor: Int?
    private var draft: String = ""

    public init(maxCount: Int = 200) {
        self.maxCount = max(1, maxCount)
    }

    /// Snapshot of recorded commands ordered from oldest to newest.
    public var items: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    /// Number of stored commands.
    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    /// Number of unique learned commands currently remembered.
    public var learnedCommandCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return Set(entries).count
    }

    /// Suggests an inline completion for `input` based on previously sent commands and learned words.
    ///
    /// Priority:
    /// 1. Most recent full command matching `input` as a prefix (exact case first, then case-insensitive).
    /// 2. When typing a multi-word command (e.g. `"relay o"`), most recently used learned word matching the trailing token (`"on"`).
    public func suggestCompletion(for input: String) -> CommandSuggestion? {
        guard !input.isEmpty else { return nil }
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let snapshot: [String] = {
            lock.lock()
            defer { lock.unlock() }
            return entries
        }()

        guard !snapshot.isEmpty else { return nil }

        // Stage 1: Full-command prefix match (newest to oldest)
        var caseInsensitiveFallback: String?
        let lowerInput = input.lowercased()

        for entry in snapshot.reversed() {
            guard entry.count > input.count else { continue }
            if entry.hasPrefix(input) {
                return CommandSuggestion(
                    fullText: entry,
                    ghostSuffix: String(entry.dropFirst(input.count))
                )
            }
            if caseInsensitiveFallback == nil && entry.lowercased().hasPrefix(lowerInput) {
                caseInsensitiveFallback = entry
            }
        }

        if let fallback = caseInsensitiveFallback {
            return CommandSuggestion(
                fullText: fallback,
                ghostSuffix: String(fallback.dropFirst(input.count))
            )
        }

        // Stage 2: Trailing word completion for multi-word commands (e.g. "motor o" -> "motor on")
        guard let lastSpaceIdx = input.lastIndex(where: { $0.isWhitespace }) else {
            return nil
        }

        let wordStart = input.index(after: lastSpaceIdx)
        guard wordStart < input.endIndex else { return nil }

        let prefixBeforeWord = String(input[..<wordStart])
        let currentWord = String(input[wordStart...])
        let lowerWord = currentWord.lowercased()
        var wordInsensitiveFallback: String?

        for entry in snapshot.reversed() {
            let tokens = entry.split(whereSeparator: { $0.isWhitespace })
            for tokenSub in tokens.reversed() {
                let token = String(tokenSub)
                guard token.count > currentWord.count else { continue }
                if token.hasPrefix(currentWord) {
                    return CommandSuggestion(
                        fullText: prefixBeforeWord + token,
                        ghostSuffix: String(token.dropFirst(currentWord.count))
                    )
                }
                if wordInsensitiveFallback == nil && token.lowercased().hasPrefix(lowerWord) {
                    wordInsensitiveFallback = token
                }
            }
        }

        if let wordFallback = wordInsensitiveFallback {
            return CommandSuggestion(
                fullText: prefixBeforeWord + wordFallback,
                ghostSuffix: String(wordFallback.dropFirst(currentWord.count))
            )
        }

        return nil
    }

    /// Whether history navigation is currently active (user has pressed Up and not returned to the draft).
    public var isNavigating: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cursor != nil
    }

    /// Records a sent command, deduplicating consecutive identical commands and capping at `maxCount`.
    /// Resets navigation state back to the live prompt.
    public func record(_ command: String) {
        guard !command.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        if entries.last != command {
            entries.append(command)
            if entries.count > maxCount {
                entries.removeFirst(entries.count - maxCount)
            }
        }
        cursor = nil
        draft = ""
    }

    /// Navigates backward (older) through command history.
    /// Preserves `currentInput` as the unsent draft when first leaving the live prompt.
    /// Returns `nil` only when history is empty.
    public func up(currentInput: String) -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard !entries.isEmpty else { return nil }

        if let currentCursor = cursor {
            let nextIndex = max(0, currentCursor - 1)
            cursor = nextIndex
            return entries[nextIndex]
        } else {
            draft = currentInput
            let lastIndex = entries.count - 1
            cursor = lastIndex
            return entries[lastIndex]
        }
    }

    /// Navigates forward (newer) through command history, restoring the saved unsent draft when moving past the newest entry.
    /// Returns `nil` when already at the live prompt (not navigating).
    public func down() -> String? {
        lock.lock()
        defer { lock.unlock() }

        guard let currentCursor = cursor else { return nil }

        if currentCursor + 1 < entries.count {
            let nextIndex = currentCursor + 1
            cursor = nextIndex
            return entries[nextIndex]
        } else {
            cursor = nil
            let restoredDraft = draft
            draft = ""
            return restoredDraft
        }
    }

    /// Resets Up/Down navigation state back to the live prompt without clearing stored history.
    public func resetNavigation() {
        lock.lock()
        defer { lock.unlock() }
        cursor = nil
        draft = ""
    }

    /// Clears all stored commands and navigation state.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        cursor = nil
        draft = ""
    }

    // MARK: - Persistence (UserDefaults)

    public static let defaultUserDefaultsKey = "TermiteMac.CommandHistory"

    /// Saves the command list as a JSON array into `UserDefaults`.
    public func save(to userDefaults: UserDefaults = .standard, key: String = CommandHistory.defaultUserDefaultsKey) throws {
        let snapshot: [String] = {
            lock.lock()
            defer { lock.unlock() }
            return entries
        }()

        let data = try JSONEncoder().encode(snapshot)
        userDefaults.set(data, forKey: key)
    }

    /// Loads the command list from a JSON array stored in `UserDefaults`.
    /// Does nothing if no data exists for `key`.
    public func load(from userDefaults: UserDefaults = .standard, key: String = CommandHistory.defaultUserDefaultsKey) throws {
        guard let data = userDefaults.data(forKey: key) else { return }
        let decoded = try JSONDecoder().decode([String].self, from: data)
        replaceEntries(decoded)
    }

    // MARK: - Persistence (File URL)

    /// Saves the command list as a pretty-printed JSON array to `url`.
    public func save(to url: URL) throws {
        let snapshot: [String] = {
            lock.lock()
            defer { lock.unlock() }
            return entries
        }()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(snapshot)

        let parentDir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        try data.write(to: url, options: .atomic)
    }

    /// Loads the command list from a JSON array file at `url`.
    public func load(from url: URL) throws {
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode([String].self, from: data)
        replaceEntries(decoded)
    }

    private func replaceEntries(_ loaded: [String]) {
        lock.lock()
        defer { lock.unlock() }

        let trimmed = loaded.filter { !$0.isEmpty }
        if trimmed.count > maxCount {
            entries = Array(trimmed.suffix(maxCount))
        } else {
            entries = trimmed
        }
        cursor = nil
        draft = ""
    }
}
