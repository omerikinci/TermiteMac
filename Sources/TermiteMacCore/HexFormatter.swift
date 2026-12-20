import Foundation

// MARK: - Hex Parse Error

public enum HexParseError: Error, LocalizedError, Equatable, Sendable {
    case invalidCharacter(Character, position: Int)
    case oddNibbleCount(Int)
    case danglingPrefix(position: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidCharacter(let ch, let position):
            return "Invalid hexadecimal character '\(ch)' at position \(position)."
        case .oddNibbleCount(let count):
            return "Odd number of hexadecimal digits (\(count)); each byte requires two hex digits."
        case .danglingPrefix(let position):
            return "Hex prefix without following digits at position \(position)."
        }
    }
}

// MARK: - Hex & Text Formatter

public enum HexFormatter {
    private static let upperHexTable: [UInt8] = Array("0123456789ABCDEF".utf8)
    private static let lowerHexTable: [UInt8] = Array("0123456789abcdef".utf8)

    /// Parses flexible hexadecimal strings into raw `Data`.
    ///
    /// Supported formats include:
    /// - Space/comma/colon/hyphen separated bytes: `"AA 55 01 0D 0A"`, `"AA:55:01"`, `"AA-55"`
    /// - Prefixed bytes: `"0xAA, 0x55"`, `"0XAA 0X55"`, `"\xAA\x55"`
    /// - Compact contiguous hex: `"AA5501"`
    ///
    /// Throws `HexParseError` on odd nibble counts, dangling prefixes, or invalid characters.
    public static func parseHexString(_ input: String) throws -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(input.utf8.count / 2)

        let scalars = Array(input)
        let count = scalars.count
        var index = 0
        var segmentNibbles: [UInt8] = []

        func flushSegment() throws {
            if segmentNibbles.isEmpty { return }
            if segmentNibbles.count % 2 != 0 {
                throw HexParseError.oddNibbleCount(segmentNibbles.count)
            }
            var i = 0
            while i < segmentNibbles.count {
                bytes.append((segmentNibbles[i] << 4) | segmentNibbles[i + 1])
                i += 2
            }
            segmentNibbles.removeAll(keepingCapacity: true)
        }

        while index < count {
            let ch = scalars[index]

            // Separators terminate the current hex segment.
            if ch.isWhitespace || ch == "," || ch == ";" || ch == ":" || ch == "-" {
                try flushSegment()
                index += 1
                continue
            }

            // Handle `\x` / `\X` escape prefix anywhere (e.g. "\xAA\x55").
            if ch == "\\" {
                if index + 1 < count, (scalars[index + 1] == "x" || scalars[index + 1] == "X") {
                    try flushSegment()
                    let prefixPos = index
                    index += 2
                    if index >= count || hexNibble(for: scalars[index]) == nil {
                        throw HexParseError.danglingPrefix(position: prefixPos)
                    }
                    continue
                } else {
                    throw HexParseError.invalidCharacter(ch, position: index)
                }
            }

            // Handle `0x` / `0X` prefix at the beginning of a segment (e.g. "0xAA, 0x55" or "0xAA55").
            if segmentNibbles.isEmpty && ch == "0" && index + 1 < count && (scalars[index + 1] == "x" || scalars[index + 1] == "X") {
                let prefixPos = index
                index += 2
                if index >= count || hexNibble(for: scalars[index]) == nil {
                    throw HexParseError.danglingPrefix(position: prefixPos)
                }
                continue
            }

            if let nibble = hexNibble(for: ch) {
                segmentNibbles.append(nibble)
                index += 1
            } else {
                throw HexParseError.invalidCharacter(ch, position: index)
            }
        }

        try flushSegment()
        return Data(bytes)
    }

    /// Formats raw bytes as space-separated two-digit hex values, e.g. `"AA 55 01 0D 0A"`.
    public static func formatHexBytes(_ data: Data, uppercase: Bool = true) -> String {
        guard !data.isEmpty else { return "" }
        let table = uppercase ? upperHexTable : lowerHexTable
        var out = [UInt8]()
        out.reserveCapacity(data.count * 3 - 1)

        var first = true
        for byte in data {
            if !first {
                out.append(0x20) // ' '
            }
            first = false
            out.append(table[Int(byte >> 4)])
            out.append(table[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Formats raw bytes into a classic Termite-style aligned Hex + ASCII dump:
    /// `0000: 41 54 2B 47 4D 52 0D 0A                           | AT+GMR..`
    public static func formatHexDump(_ data: Data, bytesPerLine: Int = 16, baseOffset: Int = 0) -> String {
        guard !data.isEmpty else { return "" }
        let width = max(1, bytesPerLine)
        let bytes = [UInt8](data)
        let total = bytes.count
        let table = upperHexTable

        // Compute hex column width (3 chars per byte: "XX ", minus 1 trailing space, plus 2 padding spaces before '|')
        let maxOffset = max(0, baseOffset) + max(0, total - 1)
        let offsetDigits = max(4, String(maxOffset, radix: 16).count)

        var lines: [String] = []
        lines.reserveCapacity((total + width - 1) / width)

        var rowOffset = 0
        while rowOffset < total {
            let rowEnd = min(rowOffset + width, total)
            let rowCount = rowEnd - rowOffset

            var line = [UInt8]()
            line.reserveCapacity(offsetDigits + 2 + width * 3 + 4 + width)

            // Offset label: e.g. "0000: "
            let currentAddr = baseOffset + rowOffset
            var addrHex = [UInt8](repeating: 0x30, count: offsetDigits) // '0'
            var v = max(0, currentAddr)
            for idx in stride(from: offsetDigits - 1, through: 0, by: -1) {
                addrHex[idx] = table[v & 0x0F]
                v >>= 4
            }
            line.append(contentsOf: addrHex)
            line.append(0x3A) // ':'
            line.append(0x20) // ' '

            // Hex bytes
            for i in 0..<width {
                if i < rowCount {
                    let b = bytes[rowOffset + i]
                    line.append(table[Int(b >> 4)])
                    line.append(table[Int(b & 0x0F)])
                } else {
                    line.append(0x20)
                    line.append(0x20)
                }
                if i < width - 1 {
                    line.append(0x20)
                }
            }

            // Separator "  | "
            line.append(0x20)
            line.append(0x20)
            line.append(0x7C) // '|'
            line.append(0x20)

            // ASCII preview
            for i in 0..<rowCount {
                let b = bytes[rowOffset + i]
                if b >= 0x20 && b <= 0x7E {
                    line.append(b)
                } else {
                    line.append(0x2E) // '.'
                }
            }

            lines.append(String(decoding: line, as: UTF8.self))
            rowOffset += width
        }

        return lines.joined(separator: "\n")
    }

    /// Decodes UTF-8 safely, falling back to ISO-8859-1 (Latin-1) byte-by-byte for any invalid UTF-8 sequences
    /// so binary serial payloads never produce garbled U+FFFD replacement characters or fail to decode.
    public static func decodeSafeUTF8(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }
        if let valid = String(data: data, encoding: .utf8) {
            return valid
        }

        var result = String()
        result.unicodeScalars.reserveCapacity(data.count)
        let bytes = [UInt8](data)
        var i = 0
        let count = bytes.count

        while i < count {
            let b0 = bytes[i]
            if b0 < 0x80 {
                result.unicodeScalars.append(UnicodeScalar(b0))
                i += 1
            } else if let (scalar, length) = decodeUTF8Scalar(bytes, at: i) {
                result.unicodeScalars.append(scalar)
                i += length
            } else {
                // Invalid UTF-8 byte: fall back to Latin-1.
                result.unicodeScalars.append(UnicodeScalar(b0))
                i += 1
            }
        }
        return result
    }

    /// Decodes UTF-8 safely (falling back to Latin-1 byte-by-byte for invalid UTF-8 sequences)
    /// and optionally represents non-printable control characters cleanly as `<00>`, `<01>`, etc.
    /// while preserving `\t`.
    public static func escapeNonPrintable(_ data: Data, escapeControlChars: Bool = true) -> String {
        guard !data.isEmpty else { return "" }

        var result = String()
        result.reserveCapacity(data.count)
        let bytes = [UInt8](data)
        let count = bytes.count
        var i = 0

        while i < count {
            let b0 = bytes[i]
            if b0 < 0x80 {
                if escapeControlChars && isEscapedControlByte(b0) {
                    appendEscapedByte(b0, to: &result)
                } else {
                    result.unicodeScalars.append(UnicodeScalar(b0))
                }
                i += 1
            } else if let (scalar, length) = decodeUTF8Scalar(bytes, at: i) {
                let value = scalar.value
                if escapeControlChars && value >= 0x80 && value <= 0x9F {
                    appendEscapedByte(UInt8(value), to: &result)
                } else {
                    result.unicodeScalars.append(scalar)
                }
                i += length
            } else {
                // Invalid UTF-8 byte: escape C1 controls or fall back to Latin-1.
                if escapeControlChars && b0 >= 0x80 && b0 <= 0x9F {
                    appendEscapedByte(b0, to: &result)
                } else {
                    result.unicodeScalars.append(UnicodeScalar(b0))
                }
                i += 1
            }
        }

        return result
    }

    /// Escapes non-printable control characters in an already decoded string while preserving `\t`.
    public static func escapeNonPrintable(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var needsEscape = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v < 0x20 && v != 0x09) || v == 0x7F || (v >= 0x80 && v <= 0x9F) {
                needsEscape = true
                break
            }
        }
        if !needsEscape { return text }

        var result = String()
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v < 0x20 && v != 0x09) || v == 0x7F || (v >= 0x80 && v <= 0x9F) {
                appendEscapedByte(UInt8(v), to: &result)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Strips ANSI CSI (`ESC [ ...`), OSC (`ESC ] ... BEL/ST`), and standard 2-byte ESC sequences.
    public static func stripANSI(_ text: String) -> String {
        guard !text.isEmpty else { return "" }

        // Fast path: scan UTF-8 bytes for ESC (0x1B) or 8-bit CSI (0xC2 0x9B).
        let utf8 = Array(text.utf8)
        let count = utf8.count
        var hasEscape = false
        for idx in 0..<count {
            let b = utf8[idx]
            if b == 0x1B || (b == 0xC2 && idx + 1 < count && utf8[idx + 1] == 0x9B) {
                hasEscape = true
                break
            }
        }
        if !hasEscape { return text }

        var output: [UInt8] = []
        output.reserveCapacity(count)
        var i = 0

        while i < count {
            let b = utf8[i]

            // 8-bit CSI (U+009B encoded in UTF-8 as 0xC2 0x9B)
            if b == 0xC2 && i + 1 < count && utf8[i + 1] == 0x9B {
                i += 2
                // Parameter bytes 0x30...0x3F
                while i < count && utf8[i] >= 0x30 && utf8[i] <= 0x3F { i += 1 }
                // Intermediate bytes 0x20...0x2F
                while i < count && utf8[i] >= 0x20 && utf8[i] <= 0x2F { i += 1 }
                // Final byte 0x40...0x7E
                if i < count && utf8[i] >= 0x40 && utf8[i] <= 0x7E { i += 1 }
                continue
            }

            if b == 0x1B {
                if i + 1 >= count {
                    // Trailing solitary ESC
                    i += 1
                    continue
                }

                let next = utf8[i + 1]
                switch next {
                case 0x5B: // '[' -> CSI sequence
                    i += 2
                    while i < count && utf8[i] >= 0x30 && utf8[i] <= 0x3F { i += 1 }
                    while i < count && utf8[i] >= 0x20 && utf8[i] <= 0x2F { i += 1 }
                    if i < count && utf8[i] >= 0x40 && utf8[i] <= 0x7E { i += 1 }

                case 0x5D: // ']' -> OSC sequence (terminated by BEL 0x07 or ST `ESC \`)
                    i += 2
                    while i < count {
                        if utf8[i] == 0x07 {
                            i += 1
                            break
                        }
                        if utf8[i] == 0x1B && i + 1 < count && utf8[i + 1] == 0x5C {
                            i += 2
                            break
                        }
                        i += 1
                    }

                case 0x50, 0x5E, 0x5F: // DCS ('P'), PM ('^'), APC ('_') terminated by ST (`ESC \`)
                    i += 2
                    while i < count {
                        if utf8[i] == 0x1B && i + 1 < count && utf8[i + 1] == 0x5C {
                            i += 2
                            break
                        }
                        i += 1
                    }

                case 0x20...0x2F: // nF escape sequences (e.g. `ESC ( B`)
                    i += 2
                    while i < count && utf8[i] >= 0x20 && utf8[i] <= 0x2F { i += 1 }
                    if i < count && utf8[i] >= 0x30 && utf8[i] <= 0x7E { i += 1 }

                case 0x40...0x7E: // 2-byte Fe/Fp/Fs sequence
                    i += 2

                default:
                    // Unknown ESC + byte; drop the ESC
                    i += 1
                }
                continue
            }

            output.append(b)
            i += 1
        }

        return String(decoding: output, as: UTF8.self)
    }

    // MARK: - Private Helpers

    @inline(__always)
    private static func hexNibble(for ch: Character) -> UInt8? {
        guard let ascii = ch.asciiValue else { return nil }
        switch ascii {
        case 0x30...0x39: return ascii - 0x30        // '0'...'9'
        case 0x41...0x46: return ascii - 0x41 + 10   // 'A'...'F'
        case 0x61...0x66: return ascii - 0x61 + 10   // 'a'...'f'
        default: return nil
        }
    }

    @inline(__always)
    private static func isEscapedControlByte(_ byte: UInt8) -> Bool {
        (byte < 0x20 && byte != 0x09) || byte == 0x7F
    }

    @inline(__always)
    private static func appendEscapedByte(_ byte: UInt8, to output: inout String) {
        output.append("<")
        output.unicodeScalars.append(UnicodeScalar(upperHexTable[Int(byte >> 4)]))
        output.unicodeScalars.append(UnicodeScalar(upperHexTable[Int(byte & 0x0F)]))
        output.append(">")
    }

    /// Attempts to decode a single multi-byte UTF-8 sequence starting at `index`.
    /// Returns the decoded `UnicodeScalar` and byte length (2...4), or `nil` if invalid.
    private static func decodeUTF8Scalar(_ bytes: [UInt8], at index: Int) -> (UnicodeScalar, Int)? {
        let count = bytes.count
        let b0 = bytes[index]

        // 2-byte sequence: 110xxxxx 10xxxxxx (U+0080...U+07FF)
        if b0 >= 0xC2 && b0 <= 0xDF {
            guard index + 1 < count else { return nil }
            let b1 = bytes[index + 1]
            guard (b1 & 0xC0) == 0x80 else { return nil }
            let codePoint = (UInt32(b0 & 0x1F) << 6) | UInt32(b1 & 0x3F)
            guard let scalar = UnicodeScalar(codePoint) else { return nil }
            return (scalar, 2)
        }

        // 3-byte sequence: 1110xxxx 10xxxxxx 10xxxxxx (U+0800...U+FFFF, excluding surrogates)
        if b0 >= 0xE0 && b0 <= 0xEF {
            guard index + 2 < count else { return nil }
            let b1 = bytes[index + 1]
            let b2 = bytes[index + 2]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { return nil }
            if b0 == 0xE0 && b1 < 0xA0 { return nil } // overlong
            if b0 == 0xED && b1 >= 0xA0 { return nil } // UTF-16 surrogate range
            let codePoint = (UInt32(b0 & 0x0F) << 12) | (UInt32(b1 & 0x3F) << 6) | UInt32(b2 & 0x3F)
            guard let scalar = UnicodeScalar(codePoint) else { return nil }
            return (scalar, 3)
        }

        // 4-byte sequence: 11110xxx 10xxxxxx 10xxxxxx 10xxxxxx (U+10000...U+10FFFF)
        if b0 >= 0xF0 && b0 <= 0xF4 {
            guard index + 3 < count else { return nil }
            let b1 = bytes[index + 1]
            let b2 = bytes[index + 2]
            let b3 = bytes[index + 3]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else { return nil }
            if b0 == 0xF0 && b1 < 0x90 { return nil } // overlong
            if b0 == 0xF4 && b1 > 0x8F { return nil } // > U+10FFFF
            let codePoint = (UInt32(b0 & 0x07) << 18)
                | (UInt32(b1 & 0x3F) << 12)
                | (UInt32(b2 & 0x3F) << 6)
                | UInt32(b3 & 0x3F)
            guard let scalar = UnicodeScalar(codePoint) else { return nil }
            return (scalar, 4)
        }

        return nil
    }
}
