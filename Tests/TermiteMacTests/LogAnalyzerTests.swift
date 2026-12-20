import Foundation
import Testing
import TermiteMacCore

@Suite("HexFormatter, LineAssembler & LogAnalyzer Tests")
struct LogAnalyzerTests {

    // MARK: - HexFormatter Tests

    @Test("HexFormatter parses flexible hex formats (spaces, 0x, \\x, colons, hyphens, contiguous, mixed case)")
    func hexFormatterParseValidFormats() throws {
        let expected = Data([0xAA, 0x55, 0x01, 0x0D, 0x0A])

        #expect(try HexFormatter.parseHexString("AA 55 01 0D 0A") == expected)
        #expect(try HexFormatter.parseHexString("0xAA 0x55 0x01 0x0D 0x0A") == expected)
        #expect(try HexFormatter.parseHexString("0XAA, 0X55, 0X01, 0X0D, 0X0A") == expected)
        #expect(try HexFormatter.parseHexString(#"\xAA\x55\x01\x0D\x0A"#) == expected)
        #expect(try HexFormatter.parseHexString(#"\Xaa \X55 \x01 \x0d \x0a"#) == expected)
        #expect(try HexFormatter.parseHexString("AA:55:01:0D:0A") == expected)
        #expect(try HexFormatter.parseHexString("AA-55-01-0D-0A") == expected)
        #expect(try HexFormatter.parseHexString("AA55010D0A") == expected)
        #expect(try HexFormatter.parseHexString("aa55010d0a") == expected)
        #expect(try HexFormatter.parseHexString("aA;55, 01:0d-0A") == expected)
        #expect(try HexFormatter.parseHexString("   \t\n ") == Data())
    }

    @Test("HexFormatter rejects odd nibbles, invalid characters, and dangling prefixes")
    func hexFormatterParseInvalidInputs() {
        // Odd nibble counts
        #expect(throws: HexParseError.oddNibbleCount(1)) {
            try HexFormatter.parseHexString("A")
        }
        #expect(throws: HexParseError.oddNibbleCount(1)) {
            try HexFormatter.parseHexString("AA 5")
        }
        #expect(throws: HexParseError.oddNibbleCount(3)) {
            try HexFormatter.parseHexString("ABC")
        }

        // Invalid characters
        #expect(throws: HexParseError.invalidCharacter("G", position: 0)) {
            try HexFormatter.parseHexString("GG")
        }
        #expect(throws: HexParseError.invalidCharacter("Z", position: 3)) {
            try HexFormatter.parseHexString("AA ZZ")
        }
        #expect(throws: HexParseError.invalidCharacter("\\", position: 0)) {
            try HexFormatter.parseHexString(#"\qAA"#)
        }

        // Dangling 0x / \x prefixes
        #expect(throws: HexParseError.danglingPrefix(position: 0)) {
            try HexFormatter.parseHexString("0x")
        }
        #expect(throws: HexParseError.danglingPrefix(position: 0)) {
            try HexFormatter.parseHexString("0x AA")
        }
        #expect(throws: HexParseError.danglingPrefix(position: 0)) {
            try HexFormatter.parseHexString(#"\x"#)
        }
        #expect(throws: HexParseError.danglingPrefix(position: 3)) {
            try HexFormatter.parseHexString(#"AA \x "#)
        }
        #expect(throws: HexParseError.danglingPrefix(position: 0)) {
            try HexFormatter.parseHexString("0xGG")
        }
    }

    @Test("HexFormatter formatHexBytes and formatHexDump produce exact aligned output")
    func hexFormatterFormatHexBytesAndDump() {
        let sample = Data("AT+GMR\r\n".utf8)
        #expect(HexFormatter.formatHexBytes(Data()) == "")
        #expect(HexFormatter.formatHexBytes(sample) == "41 54 2B 47 4D 52 0D 0A")
        #expect(HexFormatter.formatHexBytes(sample, uppercase: false) == "41 54 2b 47 4d 52 0d 0a")

        #expect(HexFormatter.formatHexDump(Data()) == "")

        let singleDump = HexFormatter.formatHexDump(sample, bytesPerLine: 16, baseOffset: 0)
        let expectedSingle = "0000: 41 54 2B 47 4D 52 0D 0A                          | AT+GMR.."
        #expect(singleDump == expectedSingle)

        let twentyBytes = Data((0x41...0x54).map { UInt8($0) }) // "ABCDEFGHIJKLMNOPQRST"
        let multiDump = HexFormatter.formatHexDump(twentyBytes, bytesPerLine: 16, baseOffset: 0x10)
        let lines = multiDump.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.count == 2)
        #expect(lines[0] == "0010: 41 42 43 44 45 46 47 48 49 4A 4B 4C 4D 4E 4F 50  | ABCDEFGHIJKLMNOP")
        #expect(lines[1] == "0020: 51 52 53 54                                      | QRST")
    }

    @Test("HexFormatter decodeSafeUTF8 handles Turkish UTF-8 and invalid raw bytes without U+FFFD")
    func hexFormatterDecodeSafeUTF8() {
        let turkish = "ğüşiöçĞÜŞİÖÇ — Seri Port Logu"
        #expect(HexFormatter.decodeSafeUTF8(Data(turkish.utf8)) == turkish)

        let invalid = Data([0xFF, 0xFE, 0x80])
        let decodedInvalid = HexFormatter.decodeSafeUTF8(invalid)
        #expect(!decodedInvalid.contains("\u{FFFD}"))
        #expect(Array(decodedInvalid.unicodeScalars.map(\.value)) == [0xFF, 0xFE, 0x80])

        var mixed = Data("Ölçüm:".utf8)
        mixed.append(contentsOf: [0xFF, 0xFE])
        mixed.append(contentsOf: "ğüş".utf8)
        let decodedMixed = HexFormatter.decodeSafeUTF8(mixed)
        #expect(decodedMixed.hasPrefix("Ölçüm:"))
        #expect(decodedMixed.hasSuffix("ğüş"))
        #expect(!decodedMixed.contains("\u{FFFD}"))
    }

    @Test("HexFormatter stripANSI removes CSI and OSC sequences while preserving plain text")
    func hexFormatterStripANSI() {
        let colored = "\u{1B}[31mERROR\u{1B}[0m: Sensor \u{1B}[1;32mOK\u{1B}[0m"
        #expect(HexFormatter.stripANSI(colored) == "ERROR: Sensor OK")

        let oscBel = "\u{1B}]0;TermiteMac Console\u{07}Boot complete"
        #expect(HexFormatter.stripANSI(oscBel) == "Boot complete")

        let oscST = "\u{1B}]2;Window Title\u{1B}\\Ready"
        #expect(HexFormatter.stripANSI(oscST) == "Ready")

        let plain = "[INFO] Sıcaklık: 24.5°C — ğüşiöçĞÜŞİÖÇ"
        #expect(HexFormatter.stripANSI(plain) == plain)
    }

    // MARK: - LineAssembler Tests

    @Test("LineAssembler handles split CRLF across chunks and multiple lines in one chunk")
    func lineAssemblerSplitCRLFAndMultipleLines() {
        let assembler = LineAssembler()
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = t1.addingTimeInterval(0.01)

        let first = assembler.append(Data("abc\r".utf8), timestamp: t1)
        #expect(first.map(\.text) == ["abc"])
        #expect(first.first?.isCompleteLine == true)

        let second = assembler.append(Data("\ndef\r\n".utf8), timestamp: t2)
        #expect(second.map(\.text) == ["def"])
        #expect(second.first?.rawBytes == Data("def\r\n".utf8))
        #expect(!assembler.hasPendingBytes)

        let batch = assembler.append(Data("line1\r\nline2\nline3\r\n".utf8))
        #expect(batch.map(\.text) == ["line1", "line2", "line3"])
        #expect(batch.allSatisfy { $0.isCompleteLine })
    }

    @Test("LineAssembler handles standalone CR delimiters")
    func lineAssemblerStandaloneCR() {
        let assembler = LineAssembler()

        let lines = assembler.append(Data("first\rsecond\rthird\r".utf8))
        #expect(lines.map(\.text) == ["first", "second", "third"])

        let part1 = assembler.append(Data("alpha\r".utf8))
        let part2 = assembler.append(Data("beta\r\n".utf8))
        #expect(part1.map(\.text) == ["alpha"])
        #expect(part2.map(\.text) == ["beta"])
    }

    @Test("LineAssembler caps continuous non-newline streams at maxLineLength")
    func lineAssemblerMaxLineLengthCap() {
        let assembler = LineAssembler(maxLineLength: 64)
        let stream = Data(repeating: UInt8(ascii: "A"), count: 150)

        let emitted = assembler.append(stream)
        #expect(emitted.count == 2)
        #expect(emitted[0].rawBytes.count == 64)
        #expect(emitted[1].rawBytes.count == 64)
        #expect(!emitted[0].isCompleteLine)
        #expect(!emitted[1].isCompleteLine)
        #expect(assembler.pendingByteCount == 22)

        let remainder = assembler.flushAll()
        #expect(remainder?.rawBytes.count == 22)
        #expect(!assembler.hasPendingBytes)
    }

    @Test("LineAssembler flushPartialIfOlderThan flushes prompt only after interval")
    func lineAssemblerFlushPartialIfOlderThan() {
        let assembler = LineAssembler()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let emitted = assembler.append(Data("MCU> ".utf8), timestamp: t0)
        #expect(emitted.isEmpty)
        #expect(assembler.hasPendingBytes)

        // Must NOT flush prematurely
        let tooEarly = assembler.flushPartialIfOlderThan(0.10, now: t0.addingTimeInterval(0.05))
        #expect(tooEarly == nil)
        #expect(assembler.hasPendingBytes)

        // Must flush once age >= interval
        let flushed = assembler.flushPartialIfOlderThan(0.10, now: t0.addingTimeInterval(0.12))
        #expect(flushed?.text == "MCU> ")
        #expect(flushed?.rawBytes == Data("MCU> ".utf8))
        #expect(!assembler.hasPendingBytes)

        // Subsequent flush returns nil
        #expect(assembler.flushPartialIfOlderThan(0.10, now: t0.addingTimeInterval(1.0)) == nil)
    }

    // MARK: - LogAnalyzer Tests

    private func makeEntry(id: UInt64, direction: LogDirection = .rx, text: String) -> LogEntry {
        LogEntry(
            id: id,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(id)),
            direction: direction,
            rawBytes: Data(text.utf8),
            text: text
        )
    }

    @Test("LogAnalyzer substring and regex search (case-sensitive and case-insensitive)")
    func logAnalyzerSubstringAndRegexSearch() {
        let analyzer = LogAnalyzer()
        let entry = makeEntry(id: 1, text: "Error: sensor error on I2C1 address 0x48")

        // Case-insensitive substring
        let ciQuery = FilterQuery(searchText: "error", isRegex: false, isCaseSensitive: false)
        let ciMatches = analyzer.matchesSearch(entry, query: ciQuery)
        #expect(ciMatches.count == 2)
        #expect(analyzer.regexError == nil)

        // Case-sensitive substring
        let csQuery = FilterQuery(searchText: "Error", isRegex: false, isCaseSensitive: true)
        let csMatches = analyzer.matchesSearch(entry, query: csQuery)
        #expect(csMatches.count == 1)
        #expect(String(entry.text[csMatches[0]]) == "Error")

        // Case-insensitive regex
        let ciRegex = FilterQuery(searchText: #"0x[0-9a-f]+"#, isRegex: true, isCaseSensitive: false)
        let ciRegexMatches = analyzer.matchesSearch(entry, query: ciRegex)
        #expect(ciRegexMatches.count == 1)
        #expect(String(entry.text[ciRegexMatches[0]]) == "0x48")

        // Case-sensitive regex
        let csRegexMiss = FilterQuery(searchText: #"i2c\d"#, isRegex: true, isCaseSensitive: true)
        #expect(analyzer.matchesSearch(entry, query: csRegexMiss).isEmpty)

        let csRegexHit = FilterQuery(searchText: #"I2C\d"#, isRegex: true, isCaseSensitive: true)
        #expect(analyzer.matchesSearch(entry, query: csRegexHit).count == 1)
    }

    @Test("LogAnalyzer handles invalid regex gracefully without crashing")
    func logAnalyzerInvalidRegexHandledGracefully() {
        let analyzer = LogAnalyzer()
        let entries = [makeEntry(id: 1, text: "ERROR: timeout")]

        let badQuery = FilterQuery(searchText: "[unclosed(", mode: .include, isRegex: true)
        let filtered = analyzer.filter(entries: entries, query: badQuery)
        #expect(filtered.isEmpty)
        #expect(analyzer.regexError != nil)

        let matchRanges = analyzer.matchesSearch(entries[0], query: badQuery)
        #expect(matchRanges.isEmpty)
        #expect(analyzer.regexError != nil)

        // Valid query clears regexError
        let goodQuery = FilterQuery(searchText: "ERROR", mode: .include, isRegex: true)
        let recovered = analyzer.filter(entries: entries, query: goodQuery)
        #expect(recovered.count == 1)
        #expect(analyzer.regexError == nil)
    }

    @Test("LogAnalyzer filter modes (.highlight, .include, .exclude) combined with directionFilter")
    func logAnalyzerFilterModesAndDirectionFilter() {
        let analyzer = LogAnalyzer()
        let entries = [
            makeEntry(id: 1, direction: .rx, text: "[INFO] Boot complete"),
            makeEntry(id: 2, direction: .tx, text: "AT+STATUS"),
            makeEntry(id: 3, direction: .rx, text: "[ERROR] I2C timeout"),
            makeEntry(id: 4, direction: .system, text: "Port opened"),
            makeEntry(id: 5, direction: .tx, text: "ERROR_TEST")
        ]

        // .highlight keeps all lines matching directionFilter
        let highlightAll = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: "ERROR", mode: .highlight, directionFilter: [.rx, .tx, .system])
        )
        #expect(highlightAll.map(\.id) == [1, 2, 3, 4, 5])

        let highlightRXOnly = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: "ERROR", mode: .highlight, directionFilter: [.rx])
        )
        #expect(highlightRXOnly.map(\.id) == [1, 3])

        // .include keeps only matching lines
        let includeAll = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: "ERROR", mode: .include, directionFilter: [.rx, .tx, .system])
        )
        #expect(includeAll.map(\.id) == [3, 5])

        let includeTXOnly = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: "ERROR", mode: .include, directionFilter: [.tx])
        )
        #expect(includeTXOnly.map(\.id) == [5])

        // .exclude hides matching lines
        let excludeRXOnly = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: "ERROR", mode: .exclude, directionFilter: [.rx])
        )
        #expect(excludeRXOnly.map(\.id) == [1])
    }

    @Test("LogAnalyzer computeHighlights resolves overlaps with search priority over highlight rules")
    func logAnalyzerComputeHighlightsOverlapPriority() {
        let analyzer = LogAnalyzer()
        let text = "CRITICAL_ERROR: bus timeout"

        let rules = [
            HighlightRule(label: "ERR", pattern: "CRITICAL_ERROR", isRegex: false, isCaseSensitive: true, color: .red, isEnabled: true),
            HighlightRule(label: "SUB", pattern: "ERROR", isRegex: false, isCaseSensitive: true, color: .purple, isEnabled: true),
            HighlightRule(label: "WARN", pattern: "timeout", isRegex: false, isCaseSensitive: false, color: .orange, isEnabled: true),
            HighlightRule(label: "DISABLED", pattern: "bus", isRegex: false, isCaseSensitive: false, color: .cyan, isEnabled: false)
        ]

        // Search match "ERROR" (.yellow, priority 0) overrides ERR rule (.red, priority 1) on "ERROR",
        // while "CRITICAL_" keeps .red, "timeout" gets .orange, and disabled "bus" is omitted.
        let query = FilterQuery(searchText: "ERROR", mode: .highlight, isRegex: false, isCaseSensitive: true)
        let highlights = analyzer.computeHighlights(for: text, query: query, rules: rules)

        #expect(highlights.count == 3)

        #expect(String(text[highlights[0].range]) == "CRITICAL_")
        #expect(highlights[0].color == .red)
        #expect(!highlights[0].isSearchMatch)

        #expect(String(text[highlights[1].range]) == "ERROR")
        #expect(highlights[1].color == .yellow)
        #expect(highlights[1].isSearchMatch)

        #expect(String(text[highlights[2].range]) == "timeout")
        #expect(highlights[2].color == .orange)
        #expect(!highlights[2].isSearchMatch)

        for i in 0..<(highlights.count - 1) {
            #expect(highlights[i].range.upperBound <= highlights[i + 1].range.lowerBound)
        }
    }

    @Test("LogAnalyzer computeStats counts errors, warnings, search matches, visible and total lines")
    func logAnalyzerComputeStats() {
        let analyzer = LogAnalyzer()
        let allEntries = [
            makeEntry(id: 1, direction: .rx, text: "[INFO] Boot OK"),
            makeEntry(id: 2, direction: .rx, text: "[WARN] Voltage low retry"),
            makeEntry(id: 3, direction: .rx, text: "[ERROR] CRC failed on packet"),
            makeEntry(id: 4, direction: .rx, text: "[ERROR] Timeout warning on sensor"),
            makeEntry(id: 5, direction: .tx, text: "RESET")
        ]

        let query = FilterQuery(searchText: "ERROR", mode: .include, isRegex: false, isCaseSensitive: false)
        let visible = analyzer.filter(entries: allEntries, query: query)
        let stats = analyzer.computeStats(
            allEntries: allEntries,
            visibleEntries: visible,
            query: query,
            rules: HighlightRule.defaults,
            rxBytes: 1024,
            txBytes: 128
        )

        #expect(stats.totalLines == 5)
        #expect(stats.visibleLines == 2)
        #expect(stats.rxBytes == 1024)
        #expect(stats.txBytes == 128)
        #expect(stats.errorCount == 2)
        #expect(stats.warnCount == 2)
        #expect(stats.searchMatchCount == 2)
    }

    @Test("LogAnalyzer filters 10,000 lines well under 1 second")
    func logAnalyzerPerformance10000Lines() {
        let analyzer = LogAnalyzer()
        var entries: [LogEntry] = []
        entries.reserveCapacity(10_000)

        for i in 0..<10_000 {
            let text: String
            if i % 50 == 0 {
                text = "[0001234ms] ERROR: I2C1 timeout polling TMP117@0x48 seq=\(i)"
            } else if i % 10 == 0 {
                text = "[0001234ms] WARN: FDCAN1 TX queue high-watermark seq=\(i)"
            } else {
                text = "[0001234ms] INFO: T=24.85C VCC=3.30V VBUS=12.05V I=140mA seq=\(i)"
            }
            entries.append(makeEntry(id: UInt64(i), direction: .rx, text: text))
        }

        let start = CFAbsoluteTimeGetCurrent()
        let substringFiltered = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: "ERROR", mode: .include, isRegex: false, isCaseSensitive: false)
        )
        let regexFiltered = analyzer.filter(
            entries: entries,
            query: FilterQuery(searchText: #"\b(ERROR|WARN)\b"#, mode: .include, isRegex: true, isCaseSensitive: false)
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        #expect(substringFiltered.count == 200)
        #expect(regexFiltered.count == 1_000)
        #expect(elapsed < 1.0, "Filtering 10,000 lines took \(elapsed)s, expected < 1.0s")
    }
}
