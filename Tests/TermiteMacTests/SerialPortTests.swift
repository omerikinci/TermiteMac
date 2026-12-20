import Darwin
import Foundation
import os
import Testing
import TermiteMacCore

// MARK: - Concurrency-Safe Test Helpers

private final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ initial: T) {
        self.storage = initial
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }

    var value: T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class SignalGate: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let signaled = OSAllocatedUnfairLock<Bool>(initialState: false)

    func signalOnce() {
        let shouldSignal = signaled.withLock { already -> Bool in
            if already { return false }
            already = true
            return true
        }
        if shouldSignal {
            semaphore.signal()
        }
    }

    func wait(timeout seconds: TimeInterval) -> Bool {
        semaphore.wait(timeout: .now() + seconds) == .success
    }
}

// MARK: - Serial Port & Transport Tests

@Suite("SerialPort & Transport Tests", .serialized)
struct SerialPortTests {

    // MARK: - PTY Helpers

    private struct PTYPair {
        let masterFD: Int32
        let slaveFD: Int32
        let slavePath: String
    }

    private func makePTYPair() throws -> PTYPair {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        let rc = Darwin.openpty(&masterFD, &slaveFD, nil, nil, nil)
        guard rc == 0, masterFD >= 0, slaveFD >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard let cPath = ttyname(slaveFD) else {
            Darwin.close(masterFD)
            Darwin.close(slaveFD)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return PTYPair(masterFD: masterFD, slaveFD: slaveFD, slavePath: String(cString: cPath))
    }

    /// Writes all bytes to a file descriptor, handling partial writes, EAGAIN, and EINTR.
    private static func writeAll(to fd: Int32, data: Data, timeout: TimeInterval = 5.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var written = 0
        let total = data.count

        return data.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else { return true }
            while written < total {
                let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
                if remainingMs <= 0 {
                    return false
                }
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let pollRC = Darwin.poll(&pfd, 1, min(remainingMs, 100))
                if pollRC < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if pollRC == 0 { continue }

                let n = Darwin.write(fd, base.advanced(by: written), total - written)
                if n > 0 {
                    written += n
                } else if n < 0 {
                    let err = errno
                    if err == EINTR || err == EAGAIN || err == EWOULDBLOCK { continue }
                    return false
                }
            }
            return true
        }
    }

    /// Reads exactly `expectedCount` bytes from `fd` using `poll` with a timeout.
    private static func readExact(from fd: Int32, count expectedCount: Int, timeout: TimeInterval = 2.0) -> Data {
        var collected = Data()
        collected.reserveCapacity(expectedCount)
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeout)

        while collected.count < expectedCount {
            let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            if remainingMs <= 0 { break }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollRC = Darwin.poll(&pfd, 1, min(remainingMs, 100))
            if pollRC < 0 {
                if errno == EINTR { continue }
                break
            }
            if pollRC == 0 { continue }

            let toRead = min(chunk.count, expectedCount - collected.count)
            let n = Darwin.read(fd, &chunk, toRead)
            if n > 0 {
                collected.append(contentsOf: chunk.prefix(n))
            } else if n == 0 {
                break
            } else {
                let err = errno
                if err == EINTR || err == EAGAIN || err == EWOULDBLOCK { continue }
                break
            }
        }
        return collected
    }

    // MARK: - Real POSIX PTY Loopback Tests

    @Test("POSIX PTY RX delivers exact bytes within 1 second")
    func posixSerialPortPTYRX() throws {
        let pty = try makePTYPair()
        defer {
            Darwin.close(pty.masterFD)
            Darwin.close(pty.slaveFD)
        }

        let port = POSIXSerialPort()
        defer { port.close() }

        let expectedPayload = Data("HELLO MCU\r\n".utf8)
        let received = LockedValue(Data())
        let gate = SignalGate()

        port.onReceive = { chunk in
            let done = received.withLock { buf -> Bool in
                buf.append(chunk)
                return buf.count >= expectedPayload.count
            }
            if done {
                gate.signalOnce()
            }
        }

        try port.open(
            path: pty.slavePath,
            config: SerialConfig(baudRate: 115200, dataBits: .eight, parity: .none, stopBits: .one)
        )
        #expect(port.isOpen)

        #expect(Self.writeAll(to: pty.masterFD, data: expectedPayload))
        #expect(gate.wait(timeout: 1.0), "Timed out waiting for RX bytes over PTY")
        #expect(received.value == expectedPayload)
    }

    @Test("POSIX PTY TX transmits exact bytes to master")
    func posixSerialPortPTYTX() throws {
        let pty = try makePTYPair()
        defer {
            Darwin.close(pty.masterFD)
            Darwin.close(pty.slaveFD)
        }

        let port = POSIXSerialPort()
        defer { port.close() }

        try port.open(
            path: pty.slavePath,
            config: SerialConfig(baudRate: 115200, dataBits: .eight, parity: .none, stopBits: .one)
        )

        let txPayload = Data("AT+VER\r\n".utf8)
        let written = try port.write(txPayload)
        #expect(written == txPayload.count)

        let readBack = Self.readExact(from: pty.masterFD, count: txPayload.count, timeout: 1.5)
        #expect(readBack == txPayload)
    }

    @Test("POSIX PTY binary frame round-trip preserves all 256 byte values (0x00...0xFF)")
    func posixSerialPortBinaryFrameRoundTripAll256Bytes() throws {
        let pty = try makePTYPair()
        defer {
            Darwin.close(pty.masterFD)
            Darwin.close(pty.slaveFD)
        }

        let port = POSIXSerialPort()
        defer { port.close() }

        let allBytes = Data((0...255).map { UInt8($0) })
        let receivedRX = LockedValue(Data())
        let rxGate = SignalGate()

        port.onReceive = { chunk in
            let done = receivedRX.withLock { buf -> Bool in
                buf.append(chunk)
                return buf.count >= allBytes.count
            }
            if done {
                rxGate.signalOnce()
            }
        }

        try port.open(
            path: pty.slavePath,
            config: SerialConfig(baudRate: 115200, dataBits: .eight, parity: .none, stopBits: .one, flowControl: .none)
        )

        // RX direction: verify cfmakeraw does not mangle \r, \n, 0x03, 0x04, 0x11, 0x13, etc.
        #expect(Self.writeAll(to: pty.masterFD, data: allBytes))
        #expect(rxGate.wait(timeout: 2.0), "Timed out receiving 256-byte binary frame")
        #expect(receivedRX.value.count == 256)
        #expect(receivedRX.value == allBytes)

        // TX direction: verify all 256 bytes arrive verbatim at masterFD
        let txWritten = try port.write(allBytes)
        #expect(txWritten == 256)
        let receivedTX = Self.readExact(from: pty.masterFD, count: 256, timeout: 2.0)
        #expect(receivedTX.count == 256)
        #expect(receivedTX == allBytes)
    }

    @Test("POSIX PTY high-throughput burst of 1,000 lines (~64 KB) arrives with zero loss")
    func posixSerialPortHighThroughputBurst1000Lines() throws {
        let pty = try makePTYPair()
        defer {
            Darwin.close(pty.masterFD)
            Darwin.close(pty.slaveFD)
        }

        let port = POSIXSerialPort()
        defer { port.close() }

        let lineCount = 1_000
        var expectedLines: [String] = []
        expectedLines.reserveCapacity(lineCount)
        var payload = Data()
        payload.reserveCapacity(lineCount * 70)

        for i in 0..<lineCount {
            let line = String(format: "[SEQ %04d] INFO: Telemetry burst frame payload 0123456789ABCDEF", i)
            expectedLines.append(line)
            payload.append(contentsOf: (line + "\r\n").utf8)
        }
        #expect(payload.count > 64_000)

        let assembler = LineAssembler()
        let state = LockedValue<(bytes: Int, lines: [String])>((0, []))
        let burstGate = SignalGate()

        port.onReceive = { chunk in
            let assembled = assembler.append(chunk)
            let completed = state.withLock { s -> Bool in
                s.bytes += chunk.count
                for item in assembled {
                    s.lines.append(item.text)
                }
                return s.lines.count >= lineCount
            }
            if completed {
                burstGate.signalOnce()
            }
        }

        try port.open(path: pty.slavePath, config: SerialConfig(baudRate: 115200))

        // Write from a background queue so PTY kernel buffers drain smoothly without backpressure stalling
        let masterFD = pty.masterFD
        let payloadCopy = payload
        let writeSucceeded = LockedValue(false)
        let writeGate = SignalGate()
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = Self.writeAll(to: masterFD, data: payloadCopy, timeout: 10.0)
            writeSucceeded.withLock { $0 = ok }
            writeGate.signalOnce()
        }

        #expect(writeGate.wait(timeout: 10.0), "Timed out writing 1,000 lines to PTY master")
        #expect(writeSucceeded.value)
        #expect(burstGate.wait(timeout: 10.0), "Timed out receiving all 1,000 lines over PTY")

        let finalState = state.value
        #expect(finalState.bytes == payload.count)
        #expect(finalState.lines.count == lineCount)
        #expect(finalState.lines == expectedLines)
        #expect(!assembler.hasPendingBytes)
    }

    @Test("POSIX PTY closing master triggers onDisconnect cleanly")
    func posixSerialPortDisconnectDetection() throws {
        let pty = try makePTYPair()
        var masterClosed = false
        defer {
            if !masterClosed {
                Darwin.close(pty.masterFD)
            }
            Darwin.close(pty.slaveFD)
        }

        let port = POSIXSerialPort()
        defer { port.close() }

        let disconnectReason = LockedValue<String?>(nil)
        let disconnectGate = SignalGate()

        port.onDisconnect = { reason in
            disconnectReason.withLock { $0 = reason }
            disconnectGate.signalOnce()
        }

        try port.open(path: pty.slavePath, config: SerialConfig(baudRate: 115200))
        #expect(port.isOpen)

        // Closing the master side of the PTY triggers EOF/hangup on the slave fd
        Darwin.close(pty.masterFD)
        masterClosed = true

        #expect(disconnectGate.wait(timeout: 2.0), "Timed out waiting for onDisconnect")
        #expect(disconnectReason.value != nil)
        #expect(!port.isOpen)
    }

    @Test("POSIXSerialPort error handling for missing path, closed write, and double open")
    func posixSerialPortErrorHandling() throws {
        let port = POSIXSerialPort()

        // 1. Non-existent path throws openFailed
        let missingPath = "/dev/cu.termitemac_nonexistent_\(UUID().uuidString)"
        do {
            try port.open(path: missingPath, config: SerialConfig())
            Issue.record("Expected openFailed for non-existent path")
        } catch let error as SerialPortError {
            guard case .openFailed(let path, _, _) = error else {
                Issue.record("Expected SerialPortError.openFailed, got \(error)")
                return
            }
            #expect(path == missingPath)
        }

        // 2. Empty path throws invalidPath
        #expect(throws: SerialPortError.invalidPath("   ")) {
            try port.open(path: "   ", config: SerialConfig())
        }

        // 3. Writing and modem control when closed throw notOpen
        #expect(throws: SerialPortError.notOpen) {
            try port.write(Data("AT\r\n".utf8))
        }
        #expect(throws: SerialPortError.notOpen) {
            try port.setDTR(true)
        }
        #expect(throws: SerialPortError.notOpen) {
            try port.setRTS(true)
        }

        // 4. Double open throws alreadyOpen
        let pty = try makePTYPair()
        defer {
            port.close()
            Darwin.close(pty.masterFD)
            Darwin.close(pty.slaveFD)
        }

        try port.open(path: pty.slavePath, config: SerialConfig())
        #expect(throws: SerialPortError.alreadyOpen) {
            try port.open(path: pty.slavePath, config: SerialConfig())
        }
    }

    // MARK: - DemoSerialSimulator Tests

    @Test("DemoSerialSimulator emits boot banner and responds to ASCII & binary commands")
    func demoSerialSimulatorBootBannerAndCommands() throws {
        // Use a long telemetry interval so periodic lines never interfere with deterministic assertions
        let sim = DemoSerialSimulator(telemetryIntervalMs: 60_000)
        defer { sim.close() }

        let receivedBuffer = LockedValue(Data())
        let condition = LockedValue<(@Sendable (Data) -> Bool)?>(nil)
        let activeGate = LockedValue<SignalGate?>(nil)

        sim.onReceive = { chunk in
            let shouldSignal = receivedBuffer.withLock { buf -> Bool in
                buf.append(chunk)
                if let pred = condition.value {
                    return pred(buf)
                }
                return false
            }
            if shouldSignal {
                activeGate.value?.signalOnce()
            }
        }

        func awaitBuffer(
            timeout: TimeInterval = 2.0,
            predicate: @escaping @Sendable (Data) -> Bool
        ) -> Data {
            let gate = SignalGate()
            activeGate.withLock { $0 = gate }
            condition.withLock { $0 = predicate }

            if predicate(receivedBuffer.value) {
                gate.signalOnce()
            }

            let ok = gate.wait(timeout: timeout)
            #expect(ok, "Timed out waiting for expected DemoSerialSimulator output")
            condition.withLock { $0 = nil }
            activeGate.withLock { $0 = nil }
            return receivedBuffer.value
        }

        func clearBuffer() {
            receivedBuffer.withLock { $0.removeAll() }
        }

        // Open -> Boot banner emitted
        try sim.open(path: SerialPortInfo.demoSimulator.path, config: SerialConfig())
        #expect(sim.isOpen)

        let bootData = awaitBuffer { data in
            let text = String(decoding: data, as: UTF8.self)
            return text.contains("[BOOT] TermiteNode-H7") && text.contains("Type HELP for commands.")
        }
        let bootText = String(decoding: bootData, as: UTF8.self)
        #expect(bootText.contains("STM32H743VI"))
        #expect(bootText.contains("Self-test PASSED"))

        // AT -> OK
        clearBuffer()
        try sim.write(Data("AT\r\n".utf8))
        let atData = awaitBuffer { data in
            String(decoding: data, as: UTF8.self).contains("OK\r\n")
        }
        #expect(String(decoding: atData, as: UTF8.self) == "OK\r\n")

        // PING -> PONG
        clearBuffer()
        try sim.write(Data("PING\r\n".utf8))
        let pingData = awaitBuffer { data in
            String(decoding: data, as: UTF8.self).contains("PONG")
        }
        #expect(String(decoding: pingData, as: UTF8.self).hasPrefix("PONG time="))

        // HELP -> command list
        clearBuffer()
        try sim.write(Data("HELP\r\n".utf8))
        let helpData = awaitBuffer { data in
            let s = String(decoding: data, as: UTF8.self)
            return s.contains("Command Reference") && s.contains("RESET")
        }
        let helpText = String(decoding: helpData, as: UTF8.self)
        for cmd in ["AT", "PING", "STATUS", "BURST", "ERR", "RESET", "HELP"] {
            #expect(helpText.contains(cmd), "HELP output should list \(cmd)")
        }

        // BURST -> 50 lines
        clearBuffer()
        try sim.write(Data("BURST\r\n".utf8))
        let burstData = awaitBuffer { data in
            String(decoding: data, as: UTF8.self).contains("[BURST 50/50]")
        }
        let burstAssembler = LineAssembler()
        let burstLines = burstAssembler.append(burstData)
        #expect(burstLines.count == 50)
        #expect(burstLines.first?.text.contains("[BURST 01/50]") == true)
        #expect(burstLines.last?.text.contains("[BURST 50/50]") == true)

        // ERR -> error message
        clearBuffer()
        try sim.write(Data("ERR\r\n".utf8))
        let errData = awaitBuffer { data in
            String(decoding: data, as: UTF8.self).contains("ERROR:")
        }
        #expect(String(decoding: errData, as: UTF8.self).contains("I2C bus timeout"))

        // RESET -> soft reset + boot banner
        clearBuffer()
        try sim.write(Data("RESET\r\n".utf8))
        let resetData = awaitBuffer { data in
            let s = String(decoding: data, as: UTF8.self)
            return s.contains("Soft reset requested") && s.contains("Type HELP for commands.")
        }
        #expect(String(decoding: resetData, as: UTF8.self).contains("[BOOT] TermiteNode-H7"))

        // Binary frame [0xAA, 0x55, 0x01, 0x00, 0x56] -> ACK frame starting with [0xAA, 0x55, 0x81]
        clearBuffer()
        let binPayload = Data([0xAA, 0x55, 0x01, 0x00, 0x56])
        try sim.write(binPayload)
        let ackData = awaitBuffer { data in
            data.count >= 5
        }
        #expect(ackData.count == 5)
        #expect(Array(ackData.prefix(3)) == [0xAA, 0x55, 0x81])
        #expect(ackData[3] == UInt8(binPayload.count))
        let expectedXor: UInt8 = 0xAA ^ 0x55 ^ 0x81 ^ UInt8(binPayload.count) ^ binPayload.reduce(0, ^)
        #expect(ackData[4] == expectedXor)
    }

    @Test("DemoSerialSimulator error handling and SerialTransportFactory")
    func demoSerialSimulatorErrorsAndFactory() throws {
        let transport = SerialTransportFactory.makeTransport(for: .demoSimulator)
        #expect(transport is DemoSerialSimulator)

        #expect(throws: SerialPortError.notOpen) {
            try transport.write(Data("AT\r\n".utf8))
        }

        try transport.open(path: SerialPortInfo.demoSimulator.path, config: SerialConfig())
        defer { transport.close() }

        try transport.setDTR(false)
        try transport.setRTS(true)
        let lines = transport.getModemLines()
        #expect(!lines.dtr)
        #expect(lines.rts)
        #expect(lines.cts)
    }

    // MARK: - SerialPortDiscovery Tests

    @Test("SerialPortDiscovery respects includeSimulator flag")
    func serialPortDiscoveryIncludeAndExcludeSimulator() {
        let withSim = SerialPortDiscovery.discoverPorts(includeSimulator: true)
        #expect(withSim.contains(SerialPortInfo.demoSimulator))
        #expect(withSim.filter { $0.isSimulated }.count == 1)

        let withoutSim = SerialPortDiscovery.discoverPorts(includeSimulator: false)
        #expect(!withoutSim.contains(SerialPortInfo.demoSimulator))
        #expect(withoutSim.allSatisfy { !$0.isSimulated })
    }
}
