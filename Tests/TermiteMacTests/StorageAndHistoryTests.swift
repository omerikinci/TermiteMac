import Foundation
import Testing
import TermiteMacCore

@Suite("LogFileManager, LiveLogWriter & CommandHistory Tests")
struct StorageAndHistoryTests {

    private func withTempDirectory(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TermiteMacTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    // MARK: - LogFileManager Export & Import Tests

    @Test("LogFileManager exports and round-trips .log and .jsonl preserving timestamps, directions, and text")
    func logFileManagerExportAndRoundTripLogAndJSONL() throws {
        try withTempDirectory { tempDir in
            let baseDate = Date(timeIntervalSince1970: 1_700_000_123.456)
            let entries: [LogEntry] = [
                LogEntry(
                    id: 1,
                    timestamp: baseDate,
                    direction: .system,
                    rawBytes: Data("Connected to /dev/cu.usbserial".utf8),
                    text: "Connected to /dev/cu.usbserial"
                ),
                LogEntry(
                    id: 2,
                    timestamp: baseDate.addingTimeInterval(1.250),
                    direction: .tx,
                    rawBytes: Data("AT+STATUS\r\n".utf8),
                    text: "AT+STATUS"
                ),
                LogEntry(
                    id: 3,
                    timestamp: baseDate.addingTimeInterval(2.500),
                    direction: .rx,
                    rawBytes: Data("OK VBUS=12.05V".utf8),
                    text: "OK VBUS=12.05V",
                    isCompleteLine: true
                )
            ]

            // 1. Export & import .log round-trip
            let logURL = tempDir.appendingPathComponent("session.log")
            try LogFileManager.exportLog(entries: entries, to: logURL, format: .log, includeTimestamps: true, displayMode: .text)

            let importedLog = try LogFileManager.importLogFile(from: logURL)
            #expect(importedLog.count == 3)
            #expect(importedLog.map(\.direction) == [.system, .tx, .rx])
            #expect(importedLog.map(\.text) == entries.map(\.text))

            let cal = Calendar.current
            for (original, imported) in zip(entries, importedLog) {
                let origComps = cal.dateComponents([.hour, .minute, .second, .nanosecond], from: original.timestamp)
                let impComps = cal.dateComponents([.hour, .minute, .second, .nanosecond], from: imported.timestamp)
                #expect(impComps.hour == origComps.hour)
                #expect(impComps.minute == origComps.minute)
                #expect(impComps.second == origComps.second)
                let origMs = Double(origComps.nanosecond ?? 0) / 1_000_000.0
                let impMs = Double(impComps.nanosecond ?? 0) / 1_000_000.0
                #expect(abs(impMs - origMs) <= 1.0)
            }

            // 2. Export & import .jsonl round-trip
            let jsonlURL = tempDir.appendingPathComponent("session.jsonl")
            try LogFileManager.exportLog(entries: entries, to: jsonlURL, format: .jsonl, includeTimestamps: true, displayMode: .text)

            let importedJSONL = try LogFileManager.importLogFile(from: jsonlURL)
            #expect(importedJSONL.count == 3)
            for (original, imported) in zip(entries, importedJSONL) {
                #expect(imported.direction == original.direction)
                #expect(imported.text == original.text)
                #expect(imported.rawBytes == original.rawBytes)
                #expect(imported.isCompleteLine == original.isCompleteLine)
                #expect(abs(imported.timestamp.timeIntervalSince1970 - original.timestamp.timeIntervalSince1970) < 0.002)
            }
        }
    }

    @Test("LogFileManager exports CSV with proper RFC-4180 escaping for commas, quotes, and newlines")
    func logFileManagerExportCSVWithRFC4180Escaping() throws {
        try withTempDirectory { tempDir in
            let timestamp = Date(timeIntervalSince1970: 1_700_000_000.0)
            let entries: [LogEntry] = [
                LogEntry(id: 1, timestamp: timestamp, direction: .rx, rawBytes: Data("plain".utf8), text: "plain"),
                LogEntry(id: 2, timestamp: timestamp, direction: .tx, rawBytes: Data("a,b".utf8), text: "val1,val2"),
                LogEntry(id: 3, timestamp: timestamp, direction: .rx, rawBytes: Data("q".utf8), text: #"say "hello", world"#),
                LogEntry(id: 4, timestamp: timestamp, direction: .system, rawBytes: Data("nl".utf8), text: "line1\nline2")
            ]

            let csvURL = tempDir.appendingPathComponent("export.csv")
            try LogFileManager.exportLog(entries: entries, to: csvURL, format: .csv, includeTimestamps: true, displayMode: .text)

            let content = try String(contentsOf: csvURL, encoding: .utf8)
            #expect(content.hasPrefix("timestamp,direction,hex,text\n"))
            #expect(content.contains(",RX,70 6C 61 69 6E,plain\n"))
            #expect(content.contains(",TX,61 2C 62,\"val1,val2\"\n"))
            #expect(content.contains(",RX,71,\"say \"\"hello\"\", world\"\n"))
            #expect(content.contains(",SYS,6E 6C,\"line1\nline2\"\n"))
        }
    }

    @Test("LogFileManager imports plain text files defaulting all lines to .rx")
    func logFileManagerImportPlainTextDefaultsToRX() throws {
        try withTempDirectory { tempDir in
            let txtURL = tempDir.appendingPathComponent("raw_dump.txt")
            let content = "Booting kernel...\nSensor ready\r\nTemperature: 25.1C\n"
            try Data(content.utf8).write(to: txtURL)

            let imported = try LogFileManager.importLogFile(from: txtURL)
            #expect(imported.count == 3)
            #expect(imported.allSatisfy { $0.direction == .rx })
            #expect(imported.map(\.text) == ["Booting kernel...", "Sensor ready", "Temperature: 25.1C"])
        }
    }

    // MARK: - LiveLogWriter Tests

    @Test("LiveLogWriter starts, appends asynchronously, flushes, stops, and tracks exact bytesWritten")
    func liveLogWriterStartAppendFlushStopAndAppendMode() throws {
        try withTempDirectory { tempDir in
            let liveURL = tempDir.appendingPathComponent("nested/live.log")
            let writer = LiveLogWriter(flushInterval: 0.2)

            #expect(!writer.isRecording)
            #expect(writer.currentURL == nil)

            try writer.start(url: liveURL, append: false)
            #expect(writer.isRecording)
            #expect(writer.currentURL == liveURL)

            writer.append("[INFO] Line 1")
            writer.append("[WARN] Line 2\n")
            let entry = LogEntry(
                id: 1,
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                direction: .rx,
                rawBytes: Data("OK".utf8),
                text: "OK"
            )
            writer.append(entry: entry, includeTimestamp: false, displayMode: .text)

            writer.flush()
            let bytesAfterFlush = writer.bytesWritten
            writer.stop()

            #expect(!writer.isRecording)
            #expect(writer.currentURL == nil)

            let expectedFirstPass = "[INFO] Line 1\n[WARN] Line 2\n[RX] OK\n"
            let writtenData = try Data(contentsOf: liveURL)
            #expect(String(decoding: writtenData, as: UTF8.self) == expectedFirstPass)
            #expect(bytesAfterFlush == UInt64(writtenData.count))
            #expect(writer.bytesWritten == UInt64(writtenData.count))

            // Re-open with append: true and verify existing content is preserved
            try writer.start(url: liveURL, append: true)
            writer.append("[SYS] Appended line")
            writer.stop()

            let finalData = try Data(contentsOf: liveURL)
            #expect(String(decoding: finalData, as: UTF8.self) == expectedFirstPass + "[SYS] Appended line\n")
            #expect(writer.bytesWritten == UInt64(finalData.count))
        }
    }

    // MARK: - CommandHistory Tests

    @Test("CommandHistory records commands, deduplicates consecutive entries, and enforces maxCount")
    func commandHistoryRecordDeduplicationAndMaxCount() {
        let history = CommandHistory(maxCount: 3)

        history.record("")
        #expect(history.count == 0)

        history.record("AT")
        history.record("AT")
        history.record("PING")
        history.record("AT") // Non-consecutive duplicate is kept
        #expect(history.items == ["AT", "PING", "AT"])
        #expect(history.count == 3)

        history.record("STATUS")
        history.record("RESET")
        #expect(history.items == ["AT", "STATUS", "RESET"])
        #expect(history.count == 3)
    }

    @Test("CommandHistory up/down navigation preserves and restores draft input")
    func commandHistoryUpDownNavigationPreservesDraft() {
        let history = CommandHistory(maxCount: 10)

        #expect(history.up(currentInput: "draft") == nil)
        #expect(history.down() == nil)
        #expect(!history.isNavigating)

        history.record("AT")
        history.record("PING")
        history.record("STATUS")

        #expect(history.down() == nil)

        // Up preserves unsent draft and steps backward newest -> oldest
        #expect(history.up(currentInput: "AT+PARTIAL") == "STATUS")
        #expect(history.isNavigating)
        #expect(history.up(currentInput: "ignored") == "PING")
        #expect(history.up(currentInput: "ignored") == "AT")
        #expect(history.up(currentInput: "ignored") == "AT")

        // Down steps forward oldest -> newest and restores draft when exiting history
        #expect(history.down() == "PING")
        #expect(history.down() == "STATUS")
        #expect(history.down() == "AT+PARTIAL")
        #expect(!history.isNavigating)
        #expect(history.down() == nil)
    }

    @Test("CommandHistory saves and loads JSON file round-trip")
    func commandHistoryJSONFileRoundTrip() throws {
        try withTempDirectory { tempDir in
            let fileURL = tempDir.appendingPathComponent("history/commands.json")

            let original = CommandHistory(maxCount: 10)
            original.record("AT")
            original.record("PING")
            original.record("STATUS")
            original.record("BURST")
            try original.save(to: fileURL)

            let loaded = CommandHistory(maxCount: 10)
            try loaded.load(from: fileURL)
            #expect(loaded.items == ["AT", "PING", "STATUS", "BURST"])

            let capped = CommandHistory(maxCount: 2)
            try capped.load(from: fileURL)
            #expect(capped.items == ["STATUS", "BURST"])
        }
    }

    @Test("CommandHistory learns sent commands and suggests inline completions by recency and trailing word")
    func commandHistoryAutocompleteLearning() {
        let history = CommandHistory(maxCount: 50)

        // Empty history never suggests
        #expect(history.suggestCompletion(for: "o") == nil)
        #expect(history.learnedCommandCount == 0)

        // Learn "on" -> typing "o" suggests "on" with ghost suffix "n"
        history.record("on")
        #expect(history.learnedCommandCount == 1)
        let onMatch = history.suggestCompletion(for: "o")
        #expect(onMatch == CommandSuggestion(fullText: "on", ghostSuffix: "n"))

        // Exact complete word does not suggest redundantly
        #expect(history.suggestCompletion(for: "on") == nil)
        #expect(history.suggestCompletion(for: "") == nil)
        #expect(history.suggestCompletion(for: "   ") == nil)

        // Most recent matching command wins ("off" beats older "on" for "o")
        history.record("off")
        #expect(history.suggestCompletion(for: "o") == CommandSuggestion(fullText: "off", ghostSuffix: "ff"))

        // Recording "on" again promotes it back to top recency
        history.record("on")
        #expect(history.suggestCompletion(for: "o") == CommandSuggestion(fullText: "on", ghostSuffix: "n"))
        #expect(history.suggestCompletion(for: "of") == CommandSuggestion(fullText: "off", ghostSuffix: "f"))

        // Case-insensitive fallback when exact case doesn't match
        history.record("STATUS")
        #expect(history.suggestCompletion(for: "st") == CommandSuggestion(fullText: "STATUS", ghostSuffix: "ATUS"))

        // Multi-word command full match AND trailing learned-word completion
        history.record("led on")
        #expect(history.suggestCompletion(for: "led ") == CommandSuggestion(fullText: "led on", ghostSuffix: "on"))
        #expect(history.suggestCompletion(for: "relay o") == CommandSuggestion(fullText: "relay on", ghostSuffix: "n"))
        #expect(history.suggestCompletion(for: "relay of") == CommandSuggestion(fullText: "relay off", ghostSuffix: "f"))

        // Clear wipes learned words cleanly
        history.clear()
        #expect(history.learnedCommandCount == 0)
        #expect(history.suggestCompletion(for: "o") == nil)
    }
}
