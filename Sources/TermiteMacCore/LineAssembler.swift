import Foundation

// MARK: - Assembled Line

public struct AssembledLine: Equatable, Sendable {
    public let text: String
    public let rawBytes: Data
    public let timestamp: Date
    public let isCompleteLine: Bool

    public init(text: String, rawBytes: Data, timestamp: Date = Date(), isCompleteLine: Bool = true) {
        self.text = text
        self.rawBytes = rawBytes
        self.timestamp = timestamp
        self.isCompleteLine = isCompleteLine
    }
}

// MARK: - Stream Line Assembler

/// Assembles arbitrary incoming USB/UART byte chunks into complete lines.
///
/// - Handles `\r\n`, `\n`, and standalone `\r` cleanly (including `\r` and `\n` split across two packets).
/// - Exposes timeout-based partial flushing (`flushPartialIfOlderThan(_:)`) so prompts without newlines
///   (such as `"login: "` or `"> "`) and raw binary frames appear promptly.
/// - Caps partial buffer growth at `maxLineLength` bytes (default 8192) to protect memory during continuous
///   newline-free binary streams.
public final class LineAssembler: @unchecked Sendable {
    public let maxLineLength: Int

    private let lock = NSLock()
    private var buffer: [UInt8] = []
    private var partialStartTimestamp: Date?
    private var lastAppendTimestamp: Date?
    private var swallowLeadingLF: Bool = false

    public init(maxLineLength: Int = 8192) {
        self.maxLineLength = max(64, maxLineLength)
        self.buffer.reserveCapacity(min(1024, self.maxLineLength))
    }

    /// Whether there are buffered partial bytes waiting for a newline or flush.
    public var hasPendingBytes: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !buffer.isEmpty
    }

    /// Number of currently buffered partial bytes.
    public var pendingByteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return buffer.count
    }

    /// Appends a chunk of incoming bytes and returns all complete lines (or max-length chunks) ready for emission.
    public func append(_ data: Data, timestamp: Date = Date()) -> [AssembledLine] {
        guard !data.isEmpty else { return [] }

        lock.lock()
        defer { lock.unlock() }

        var emitted: [AssembledLine] = []
        let bytes = [UInt8](data)
        let count = bytes.count
        var i = 0

        while i < count {
            let byte = bytes[i]

            // If the previous chunk ended right after a standalone `\r`, absorb an immediately following `\n`
            // so a split `\r\n` does not produce a spurious empty line.
            if swallowLeadingLF {
                swallowLeadingLF = false
                if byte == 0x0A { // '\n'
                    i += 1
                    continue
                }
            }

            if byte == 0x0D { // '\r'
                let lineTimestamp = partialStartTimestamp ?? timestamp
                let contentBytes = buffer

                var rawBytes = buffer
                rawBytes.append(0x0D)
                if i + 1 < count && bytes[i + 1] == 0x0A {
                    rawBytes.append(0x0A)
                    i += 2
                } else {
                    if i + 1 == count {
                        // Next chunk might start with '\n' completing a split CRLF.
                        swallowLeadingLF = true
                    }
                    i += 1
                }

                let text = HexFormatter.decodeSafeUTF8(Data(contentBytes))
                emitted.append(
                    AssembledLine(
                        text: text,
                        rawBytes: Data(rawBytes),
                        timestamp: lineTimestamp,
                        isCompleteLine: true
                    )
                )

                buffer.removeAll(keepingCapacity: true)
                partialStartTimestamp = nil
                lastAppendTimestamp = nil
                continue
            }

            if byte == 0x0A { // '\n'
                let lineTimestamp = partialStartTimestamp ?? timestamp
                let contentBytes = buffer

                var rawBytes = buffer
                rawBytes.append(0x0A)

                let text = HexFormatter.decodeSafeUTF8(Data(contentBytes))
                emitted.append(
                    AssembledLine(
                        text: text,
                        rawBytes: Data(rawBytes),
                        timestamp: lineTimestamp,
                        isCompleteLine: true
                    )
                )

                buffer.removeAll(keepingCapacity: true)
                partialStartTimestamp = nil
                lastAppendTimestamp = nil
                i += 1
                continue
            }

            if buffer.isEmpty {
                partialStartTimestamp = timestamp
            }
            buffer.append(byte)
            lastAppendTimestamp = timestamp
            i += 1

            // Prevent unbounded memory growth on continuous binary streams without newlines.
            if buffer.count >= maxLineLength {
                let lineTimestamp = partialStartTimestamp ?? timestamp
                let chunkData = Data(buffer)
                let text = HexFormatter.decodeSafeUTF8(chunkData)
                emitted.append(
                    AssembledLine(
                        text: text,
                        rawBytes: chunkData,
                        timestamp: lineTimestamp,
                        isCompleteLine: false
                    )
                )
                buffer.removeAll(keepingCapacity: true)
                partialStartTimestamp = nil
                lastAppendTimestamp = nil
            }
        }

        return emitted
    }

    /// Flushes the buffered partial line if no new bytes have arrived for at least `interval` seconds.
    public func flushPartialIfOlderThan(_ interval: TimeInterval, now: Date = Date()) -> (text: String, rawBytes: Data)? {
        lock.lock()
        defer { lock.unlock() }

        guard !buffer.isEmpty, let lastUpdate = lastAppendTimestamp else {
            return nil
        }

        guard now.timeIntervalSince(lastUpdate) >= interval else {
            return nil
        }

        let rawData = Data(buffer)
        let text = HexFormatter.decodeSafeUTF8(rawData)
        buffer.removeAll(keepingCapacity: true)
        partialStartTimestamp = nil
        lastAppendTimestamp = nil
        return (text: text, rawBytes: rawData)
    }

    /// Immediately flushes and returns any buffered partial bytes, or `nil` if empty.
    public func flushAll() -> (text: String, rawBytes: Data)? {
        lock.lock()
        defer { lock.unlock() }

        guard !buffer.isEmpty else {
            return nil
        }

        let rawData = Data(buffer)
        let text = HexFormatter.decodeSafeUTF8(rawData)
        buffer.removeAll(keepingCapacity: true)
        partialStartTimestamp = nil
        lastAppendTimestamp = nil
        return (text: text, rawBytes: rawData)
    }

    /// Clears all buffered bytes and parser state.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }

        buffer.removeAll(keepingCapacity: false)
        partialStartTimestamp = nil
        lastAppendTimestamp = nil
        swallowLeadingLF = false
    }
}
