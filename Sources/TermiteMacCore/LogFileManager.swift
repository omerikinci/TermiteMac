import Foundation

// MARK: - Export Format

public enum ExportFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case log = "Log (.log)"
    case csv = "CSV (.csv)"
    case jsonl = "JSON Lines (.jsonl)"

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .log: return "log"
        case .csv: return "csv"
        case .jsonl: return "jsonl"
        }
    }
}

// MARK: - Live Session Logger

/// Streams incoming/outgoing serial log lines asynchronously to disk on a dedicated serial queue
/// with periodic synchronization so logs survive crashes with minimal overhead.
public final class LiveLogWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.termitemac.livelogwriter", qos: .utility)
    private let stateLock = NSLock()
    private let flushInterval: TimeInterval
    private let flushByteThreshold: UInt64 = 64 * 1024

    private var fileHandle: FileHandle?
    private var flushTimer: DispatchSourceTimer?
    private var unflushedBytes: UInt64 = 0

    private var _isRecording: Bool = false
    private var _currentURL: URL?
    private var _bytesWritten: UInt64 = 0

    public init(flushInterval: TimeInterval = 1.0) {
        self.flushInterval = max(0.1, flushInterval)
    }

    deinit {
        stop()
    }

    public var isRecording: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRecording
    }

    public var currentURL: URL? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _currentURL
    }

    public var bytesWritten: UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _bytesWritten
    }

    /// Starts recording log output to `url`, creating parent directories and the file if needed.
    public func start(url: URL, append: Bool = false) throws {
        stop()

        let fm = FileManager.default
        let parentDir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }

        let handle = try FileHandle(forWritingTo: url)
        let initialSize: UInt64
        if append {
            initialSize = try handle.seekToEnd()
        } else {
            try handle.truncate(atOffset: 0)
            initialSize = 0
        }

        queue.sync {
            self.fileHandle = handle
            self.unflushedBytes = 0

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            let intervalMs = Int(self.flushInterval * 1000.0)
            timer.schedule(deadline: .now() + .milliseconds(intervalMs), repeating: .milliseconds(intervalMs))
            timer.setEventHandler { [weak self] in
                guard let self, let fh = self.fileHandle, self.unflushedBytes > 0 else { return }
                try? fh.synchronize()
                self.unflushedBytes = 0
            }
            timer.resume()
            self.flushTimer = timer
        }

        stateLock.lock()
        _isRecording = true
        _currentURL = url
        _bytesWritten = initialSize
        stateLock.unlock()
    }

    /// Asynchronously appends a single text line (adding a trailing `\n` if missing).
    public func append(_ line: String) {
        let payloadString = line.hasSuffix("\n") ? line : line + "\n"
        guard let data = payloadString.data(using: .utf8), !data.isEmpty else { return }

        queue.async { [weak self] in
            guard let self, let fh = self.fileHandle else { return }
            do {
                try fh.write(contentsOf: data)
                let written = UInt64(data.count)
                self.unflushedBytes += written

                self.stateLock.lock()
                self._bytesWritten += written
                self.stateLock.unlock()

                if self.unflushedBytes >= self.flushByteThreshold {
                    try? fh.synchronize()
                    self.unflushedBytes = 0
                }
            } catch {
                // Keep writer resilient if disk write fails transiently.
            }
        }
    }

    /// Convenience helper to format and append a `LogEntry`.
    public func append(entry: LogEntry, includeTimestamp: Bool = true, displayMode: DisplayMode = .text) {
        let formatted = LogFileManager.formatLogLine(
            entry: entry,
            includeTimestamps: includeTimestamp,
            displayMode: displayMode
        )
        append(formatted)
    }

    /// Drains pending writes and forces an fsync to disk.
    public func flush() {
        queue.sync {
            guard let fh = self.fileHandle else { return }
            try? fh.synchronize()
            self.unflushedBytes = 0
        }
    }

    /// Stops recording, flushes all queued data, and closes the underlying file handle.
    public func stop() {
        queue.sync {
            self.flushTimer?.cancel()
            self.flushTimer = nil
            if let fh = self.fileHandle {
                try? fh.synchronize()
                try? fh.close()
                self.fileHandle = nil
            }
            self.unflushedBytes = 0
        }

        stateLock.lock()
        _isRecording = false
        _currentURL = nil
        stateLock.unlock()
    }
}

// MARK: - Log File Import & Export Manager

public enum LogFileManager {
    private struct JSONLLogRecord: Codable {
        let id: UInt64
        let timestamp: String
        let direction: String
        let hex: String
        let text: String
        let byteCount: Int
        let isCompleteLine: Bool
    }

    /// Exports log entries to `.log`, `.csv`, or `.jsonl` format.
    public static func exportLog(
        entries: [LogEntry],
        to url: URL,
        format: ExportFormat,
        includeTimestamps: Bool = true,
        displayMode: DisplayMode = .text
    ) throws {
        let outputData: Data

        switch format {
        case .log:
            var lines: [String] = []
            lines.reserveCapacity(entries.count)
            for entry in entries {
                lines.append(formatLogLine(entry: entry, includeTimestamps: includeTimestamps, displayMode: displayMode))
            }
            let content = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
            outputData = Data(content.utf8)

        case .csv:
            var lines: [String] = ["timestamp,direction,hex,text"]
            lines.reserveCapacity(entries.count + 1)
            for entry in entries {
                let ts = includeTimestamps ? formatISO8601(entry.timestamp) : ""
                let dir = entry.direction.rawValue
                let hex = HexFormatter.formatHexBytes(entry.rawBytes)
                let text = formatBody(entry: entry, displayMode: displayMode)
                let row = [
                    escapeCSV(ts),
                    escapeCSV(dir),
                    escapeCSV(hex),
                    escapeCSV(text)
                ].joined(separator: ",")
                lines.append(row)
            }
            let content = lines.joined(separator: "\n") + "\n"
            outputData = Data(content.utf8)

        case .jsonl:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var data = Data()
            for entry in entries {
                let record = JSONLLogRecord(
                    id: entry.id,
                    timestamp: includeTimestamps ? formatISO8601(entry.timestamp) : "",
                    direction: entry.direction.rawValue,
                    hex: HexFormatter.formatHexBytes(entry.rawBytes),
                    text: formatBody(entry: entry, displayMode: displayMode),
                    byteCount: entry.rawBytes.count,
                    isCompleteLine: entry.isCompleteLine
                )
                let encoded = try encoder.encode(record)
                data.append(encoded)
                data.append(0x0A) // '\n'
            }
            outputData = data
        }

        let parentDir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path) {
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        try outputData.write(to: url, options: .atomic)
    }

    /// Imports a saved `.log`, `.txt`, or `.jsonl` file into `[LogEntry]` for offline filtering and analysis.
    ///
    /// Automatically recognizes TermiteMac's `[HH:mm:ss.SSS] [RX]` / `[TX]` / `[SYS]` format,
    /// `[RX]` / `[TX]` / `[SYS]` without timestamps, and `.jsonl` exports. Plain text lines default to `.rx`.
    public static func importLogFile(from url: URL) throws -> [LogEntry] {
        let rawData = try Data(contentsOf: url)
        guard !rawData.isEmpty else { return [] }

        let fallbackDate = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? Date()
        let content = HexFormatter.decodeSafeUTF8(rawData)
        let lines = splitLines(content)

        let calendar = Calendar.current
        let baseDateComponents = calendar.dateComponents([.year, .month, .day], from: fallbackDate)
        let jsonDecoder = JSONDecoder()

        var entries: [LogEntry] = []
        entries.reserveCapacity(lines.count)

        var nextID: UInt64 = 1
        for line in lines {
            // Attempt JSONL parsing when extension is .jsonl or line looks like a JSONL log record.
            if line.hasPrefix("{"),
               let lineData = line.data(using: .utf8),
               let record = try? jsonDecoder.decode(JSONLLogRecord.self, from: lineData) {
                let direction = LogDirection(rawValue: record.direction) ?? .rx
                let timestamp = parseISO8601(record.timestamp) ?? fallbackDate
                let rawBytes = (try? HexFormatter.parseHexString(record.hex)) ?? Data(record.text.utf8)
                entries.append(
                    LogEntry(
                        id: nextID,
                        timestamp: timestamp,
                        direction: direction,
                        rawBytes: rawBytes,
                        text: record.text,
                        isCompleteLine: record.isCompleteLine
                    )
                )
                nextID += 1
                continue
            }

            let parsed = parseTermiteLine(line, baseDateComponents: baseDateComponents, calendar: calendar, fallbackDate: fallbackDate)
            entries.append(
                LogEntry(
                    id: nextID,
                    timestamp: parsed.timestamp,
                    direction: parsed.direction,
                    rawBytes: Data(parsed.text.utf8),
                    text: parsed.text,
                    isCompleteLine: true
                )
            )
            nextID += 1
        }

        return entries
    }

    // MARK: - Formatting & Parsing Helpers

    internal static func formatLogLine(
        entry: LogEntry,
        includeTimestamps: Bool,
        displayMode: DisplayMode
    ) -> String {
        let body = formatBody(entry: entry, displayMode: displayMode)
        if includeTimestamps {
            return "[\(LogAnalyzer.formatTimestamp(entry.timestamp))] [\(entry.direction.rawValue)] \(body)"
        } else {
            return "[\(entry.direction.rawValue)] \(body)"
        }
    }

    private static func formatBody(entry: LogEntry, displayMode: DisplayMode) -> String {
        switch displayMode {
        case .text:
            return HexFormatter.stripANSI(entry.text)
        case .hex:
            return HexFormatter.formatHexBytes(entry.rawBytes)
        case .split:
            return HexFormatter.formatHexDump(entry.rawBytes)
        }
    }

    private static func escapeCSV(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }

    private static func splitLines(_ text: String) -> [String] {
        var result: [String] = []
        let chars = Array(text)
        let count = chars.count
        var start = 0
        var i = 0

        while i < count {
            if chars[i] == "\r\n" {
                result.append(String(chars[start..<i]))
                i += 1
                start = i
            } else if chars[i] == "\n" || chars[i] == "\r" {
                result.append(String(chars[start..<i]))
                i += 1
                start = i
            } else {
                i += 1
            }
        }

        if start < count {
            result.append(String(chars[start..<count]))
        }
        return result
    }

    private static func parseTermiteLine(
        _ line: String,
        baseDateComponents: DateComponents,
        calendar: Calendar,
        fallbackDate: Date
    ) -> (timestamp: Date, direction: LogDirection, text: String) {
        var remaining = Substring(line)
        var parsedDate = fallbackDate
        var parsedDirection: LogDirection = .rx

        // 1. Optional leading timestamp: `[HH:mm:ss.SSS]`
        if remaining.hasPrefix("["),
           let closeBracket = remaining.firstIndex(of: "]") {
            let inner = remaining[remaining.index(after: remaining.startIndex)..<closeBracket]
            if let date = parseTimeOfDay(inner, baseDateComponents: baseDateComponents, calendar: calendar) {
                parsedDate = date
                remaining = remaining[remaining.index(after: closeBracket)...]
                if remaining.hasPrefix(" ") {
                    remaining = remaining.dropFirst()
                }
            }
        }

        // 2. Optional direction tag: `[RX]`, `[TX]`, `[SYS]`
        if remaining.hasPrefix("["),
           let closeBracket = remaining.firstIndex(of: "]") {
            let tag = remaining[remaining.index(after: remaining.startIndex)..<closeBracket]
            if let dir = LogDirection(rawValue: String(tag)) {
                parsedDirection = dir
                remaining = remaining[remaining.index(after: closeBracket)...]
                if remaining.hasPrefix(" ") {
                    remaining = remaining.dropFirst()
                }
                return (parsedDate, parsedDirection, String(remaining))
            }
        }

        // If we parsed a timestamp but no direction tag, return remaining text; otherwise return original line.
        if parsedDate != fallbackDate {
            return (parsedDate, .rx, String(remaining))
        }
        return (fallbackDate, .rx, line)
    }

    private static func parseTimeOfDay(
        _ text: Substring,
        baseDateComponents: DateComponents,
        calendar: Calendar
    ) -> Date? {
        // Expected: HH:mm:ss.SSS (12 chars) or HH:mm:ss (8 chars)
        let bytes = Array(text.utf8)
        guard bytes.count == 12 || bytes.count == 8 else { return nil }
        guard bytes[2] == 0x3A, bytes[5] == 0x3A else { return nil } // ':'

        guard let hour = parseTwoDigits(bytes[0], bytes[1]), (0...23).contains(hour),
              let minute = parseTwoDigits(bytes[3], bytes[4]), (0...59).contains(minute),
              let second = parseTwoDigits(bytes[6], bytes[7]), (0...59).contains(second) else {
            return nil
        }

        var millis = 0
        if bytes.count == 12 {
            guard bytes[8] == 0x2E, // '.'
                  let m = parseThreeDigits(bytes[9], bytes[10], bytes[11]) else {
                return nil
            }
            millis = m
        }

        var comps = baseDateComponents
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        comps.nanosecond = millis * 1_000_000
        return calendar.date(from: comps)
    }

    @inline(__always)
    private static func parseTwoDigits(_ a: UInt8, _ b: UInt8) -> Int? {
        guard a >= 0x30, a <= 0x39, b >= 0x30, b <= 0x39 else { return nil }
        return Int(a - 0x30) * 10 + Int(b - 0x30)
    }

    @inline(__always)
    private static func parseThreeDigits(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> Int? {
        guard a >= 0x30, a <= 0x39, b >= 0x30, b <= 0x39, c >= 0x30, c <= 0x39 else { return nil }
        return Int(a - 0x30) * 100 + Int(b - 0x30) * 10 + Int(c - 0x30)
    }

    private static func formatISO8601(_ date: Date) -> String {
        let interval = date.timeIntervalSince1970
        let wholeSeconds = floor(interval)
        let millis = min(999, max(0, Int(((interval - wholeSeconds) * 1000.0).rounded(.down))))

        var rawTime = time_t(wholeSeconds)
        var tmValue = tm()
        gmtime_r(&rawTime, &tmValue)

        let year = Int(tmValue.tm_year) + 1900
        let month = Int(tmValue.tm_mon) + 1
        let day = Int(tmValue.tm_mday)
        let hour = Int(tmValue.tm_hour)
        let minute = Int(tmValue.tm_min)
        let second = Int(tmValue.tm_sec)

        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            year, month, day, hour, minute, second, millis
        )
    }

    private static func parseISO8601(_ string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}
