import Foundation
import os

// MARK: - Demo Embedded MCU Serial Simulator

/// Virtual serial transport that simulates a realistic embedded STM32/ESP32 sensor controller.
/// Emits a boot banner, periodic telemetry with `INFO`/`OK`/`WARN`/`ERROR` events, and
/// responds interactively to both ASCII commands and raw binary/HEX frames.
public final class DemoSerialSimulator: SerialTransport, @unchecked Sendable {

    private struct State {
        var isOpen: Bool = false
        var config: SerialConfig = SerialConfig()
        var bootDate: Date = Date()
        var tickCount: UInt64 = 0
        var rxLineBuffer: String = ""
        var dtr: Bool = true
        var rts: Bool = true
        var timer: (any DispatchSourceTimer)?
        var onReceive: (@Sendable (Data) -> Void)?
        var onDisconnect: (@Sendable (String?) -> Void)?
    }

    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())
    private let queue = DispatchQueue(label: "com.termitemac.serial.demo-simulator", qos: .userInitiated)
    private let telemetryIntervalMs: Int

    /// Creates a new demo simulator.
    /// - Parameter telemetryIntervalMs: Interval between periodic telemetry lines (default 1200 ms).
    public init(telemetryIntervalMs: Int = 1200) {
        self.telemetryIntervalMs = max(100, telemetryIntervalMs)
    }

    deinit {
        close()
    }

    // MARK: - SerialTransport Properties

    public var isOpen: Bool {
        stateLock.withLock { $0.isOpen }
    }

    public var onReceive: (@Sendable (Data) -> Void)? {
        get { stateLock.withLock { $0.onReceive } }
        set { stateLock.withLock { $0.onReceive = newValue } }
    }

    public var onDisconnect: (@Sendable (String?) -> Void)? {
        get { stateLock.withLock { $0.onDisconnect } }
        set { stateLock.withLock { $0.onDisconnect = newValue } }
    }

    // MARK: - Open / Close

    public func open(path: String, config: SerialConfig) throws {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + .milliseconds(telemetryIntervalMs),
            repeating: .milliseconds(telemetryIntervalMs),
            leeway: .milliseconds(50)
        )
        timer.setEventHandler { [weak self] in
            self?.emitPeriodicTelemetry()
        }

        let started = stateLock.withLock { state -> Bool in
            if state.isOpen {
                return false
            }
            state.isOpen = true
            state.config = config
            state.bootDate = Date()
            state.tickCount = 0
            state.rxLineBuffer = ""
            state.dtr = config.dtrOnConnect
            state.rts = config.rtsOnConnect
            state.timer = timer
            return true
        }

        guard started else {
            timer.setEventHandler {}
            timer.cancel()
            timer.resume()
            throw SerialPortError.alreadyOpen
        }

        timer.resume()

        // Emit boot banner asynchronously so open() returns cleanly before callbacks fire
        queue.async { [weak self] in
            self?.emitBootBanner()
        }
    }

    public func close() {
        let timer = stateLock.withLock { state -> (any DispatchSourceTimer)? in
            guard state.isOpen else { return nil }
            state.isOpen = false
            state.rxLineBuffer = ""
            let existing = state.timer
            state.timer = nil
            return existing
        }
        timer?.cancel()
    }

    // MARK: - Write

    @discardableResult
    public func write(_ data: Data) throws -> Int {
        guard isOpen else {
            throw SerialPortError.notOpen
        }
        guard !data.isEmpty else {
            return 0
        }

        let byteCount = data.count

        if Self.isBinaryPayload(data) {
            queue.async { [weak self] in
                self?.handleBinaryFrame(data)
            }
            return byteCount
        }

        let incomingText = String(decoding: data, as: UTF8.self)
        queue.async { [weak self] in
            self?.handleTextInput(incomingText)
        }

        return byteCount
    }

    // MARK: - Modem Lines

    public func setDTR(_ enabled: Bool) throws {
        let ok = stateLock.withLock { state -> Bool in
            guard state.isOpen else { return false }
            state.dtr = enabled
            return true
        }
        guard ok else { throw SerialPortError.notOpen }
    }

    public func setRTS(_ enabled: Bool) throws {
        let ok = stateLock.withLock { state -> Bool in
            guard state.isOpen else { return false }
            state.rts = enabled
            return true
        }
        guard ok else { throw SerialPortError.notOpen }
    }

    public func getModemLines() -> (dtr: Bool, rts: Bool, cts: Bool, dsr: Bool, dcd: Bool) {
        stateLock.withLock { state in
            guard state.isOpen else {
                return (false, false, false, false, false)
            }
            return (dtr: state.dtr, rts: state.rts, cts: true, dsr: true, dcd: true)
        }
    }

    // MARK: - Boot & Telemetry Output (called on `queue`)

    private func emitBootBanner() {
        let configSummary = stateLock.withLock { $0.config.summary }
        let lines = [
            "============================================================",
            "[BOOT] TermiteNode-H7 Embedded Sensor Controller v2.4.1",
            "[INFO] MCU: STM32H743VI @ 480MHz | UART1: \(configSummary)",
            "[INFO] Flash: 2048KB | SRAM: 1024KB | UniqueID: 0x3A8F-0042",
            "[INFO] Initializing I2C1 (400kHz) ... TMP117@0x48 BME280@0x76 OK",
            "[INFO] Initializing FDCAN1 (500kbps) ... bus sync READY",
            "[WARN] RTC backup battery low (2.41V) — using monotonic uptime",
            "[OK]   Self-test PASSED (0 faults). Type HELP for commands.",
            "============================================================"
        ]
        emitText(lines.joined(separator: "\r\n") + "\r\n")
    }

    private func emitPeriodicTelemetry() {
        let snapshot = stateLock.withLock { state -> (open: Bool, tick: UInt64, uptimeMs: Int) in
            guard state.isOpen else { return (false, 0, 0) }
            state.tickCount += 1
            let uptime = Int(Date().timeIntervalSince(state.bootDate) * 1000)
            return (true, state.tickCount, uptime)
        }
        guard snapshot.open else { return }

        let tick = snapshot.tick
        let t = Double(tick)
        let tempC = 24.5 + sin(t * 0.35) * 1.8
        let vcc = 3.30 + cos(t * 0.25) * 0.02
        let vbus = 12.05 + sin(t * 0.18) * 0.08
        let currentMa = 138 + Int(sin(t * 0.5) * 14)

        if tick % 13 == 0 {
            emitText(
                String(
                    format: "[%07dms] ERROR: I2C1 timeout polling TMP117@0x48 (bus busy, retry 3/3)\r\n",
                    snapshot.uptimeMs
                )
            )
            return
        }

        if tick % 13 == 1 && tick > 1 {
            emitText(
                String(
                    format: "[%07dms] INFO: I2C1 bus recovered — TMP117@0x48 OK (temp=%.2fC)\r\n",
                    snapshot.uptimeMs,
                    tempC
                )
            )
            return
        }

        if tick % 6 == 0 {
            emitText(
                String(
                    format: "[%07dms] WARN: FDCAN1 TX queue high-watermark (78%%) | VBUS=%.2fV I=%dmA\r\n",
                    snapshot.uptimeMs,
                    vbus,
                    currentMa
                )
            )
            return
        }

        emitText(
            String(
                format: "[%07dms] INFO: T=%.2fC VCC=%.2fV VBUS=%.2fV I=%dmA I2C=OK CAN=OK\r\n",
                snapshot.uptimeMs,
                tempC,
                vcc,
                vbus,
                currentMa
            )
        )
    }

    // MARK: - Command Handling (called on `queue`)

    private func handleTextInput(_ text: String) {
        let commandsToRun: [String] = stateLock.withLock { state in
            guard state.isOpen else { return [] }
            state.rxLineBuffer.append(text)

            var commands: [String] = []

            // Split on CR/LF terminators
            let normalized = state.rxLineBuffer
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")

            if normalized.contains("\n") {
                let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                for part in parts.dropLast() {
                    let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        commands.append(trimmed)
                    }
                }
                state.rxLineBuffer = String(parts.last ?? "")
            } else {
                // Support LineEnding.none sends for complete single-shot known commands
                let candidate = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.count >= 2 && Self.knownCommands.contains(candidate.uppercased()) {
                    commands.append(candidate)
                    state.rxLineBuffer = ""
                }
            }

            return commands
        }

        for cmd in commandsToRun {
            executeCommand(cmd)
        }
    }

    private static let knownCommands: Set<String> = [
        "HELP", "AT", "PING", "STATUS", "TEMP", "BURST", "ERR", "HEX", "RESET"
    ]

    private func executeCommand(_ rawCommand: String) {
        guard isOpen else { return }
        let normalized = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = normalized.uppercased()

        switch upper {
        case "HELP":
            let helpLines = [
                "--- TermiteNode Command Reference ---",
                "  AT      : Modem attention check (returns OK)",
                "  PING    : Latency ping (returns PONG time=<ms>)",
                "  STATUS  : Detailed MCU, power, and bus status report",
                "  TEMP    : Read TMP117 / BME280 temperature & climate sensors",
                "  BURST   : Emit 50 rapid mixed-severity log lines",
                "  ERR     : Simulate an I2C bus timeout fault",
                "  HEX     : Emit a binary telemetry frame (0xAA 0x55 ...)",
                "  RESET   : Soft-reboot controller and replay boot log",
                "  HELP    : Show this help menu",
                "  <BIN>   : Any binary payload replies with 0xAA 0x55 0x81 <len> <xor>"
            ]
            emitText(helpLines.joined(separator: "\r\n") + "\r\n")

        case "AT":
            emitText("OK\r\n")

        case "PING":
            let uptimeMs = stateLock.withLock {
                Int(Date().timeIntervalSince($0.bootDate) * 1000)
            }
            emitText("PONG time=\(uptimeMs)ms\r\n")

        case "STATUS":
            let snap = stateLock.withLock { state in
                (
                    uptimeSec: Date().timeIntervalSince(state.bootDate),
                    ticks: state.tickCount,
                    config: state.config.summary,
                    dtr: state.dtr,
                    rts: state.rts
                )
            }
            let report = [
                "--- MCU STATUS REPORT ---",
                String(format: "  Firmware : TermiteNode-H7 v2.4.1 (uptime %.1fs, ticks %llu)", snap.uptimeSec, snap.ticks),
                "  UART1    : \(snap.config) | DTR=\(snap.dtr ? 1 : 0) RTS=\(snap.rts ? 1 : 0) CTS=1 DSR=1",
                "  Power    : VCC=3.30V | VBUS=12.06V | Current=141mA",
                "  Sensors  : TMP117@0x48=OK (24.85C) | BME280@0x76=OK (46.2% RH)",
                "  Buses    : I2C1=OK (0 err) | FDCAN1=READY (500kbps)",
                "  Heap     : 184KB / 512KB used (35.9%) | State: READY"
            ]
            emitText(report.joined(separator: "\r\n") + "\r\n")

        case "TEMP":
            let tick = stateLock.withLock { $0.tickCount }
            let tempC = 24.5 + sin(Double(tick) * 0.35) * 1.8
            let humidity = 45.0 + cos(Double(tick) * 0.2) * 3.5
            let pressure = 1013.2 + sin(Double(tick) * 0.1) * 1.4
            emitText(
                String(
                    format: "[INFO] SENSOR TMP117=%.2fC | BME280=%.1f%% RH %.1fhPa | Status=OK\r\n",
                    tempC,
                    humidity,
                    pressure
                )
            )

        case "BURST":
            var burst = String()
            burst.reserveCapacity(4096)
            for idx in 1...50 {
                let level: String
                let detail: String
                if idx % 17 == 0 {
                    level = "ERROR"
                    detail = "CRC mismatch on CAN frame 0x2F1 (expected 0x9C, got 0x4A)"
                } else if idx % 7 == 0 {
                    level = "WARN"
                    detail = "ADC sample jitter +3.4us on CH\(idx % 4)"
                } else if idx % 5 == 0 {
                    level = "OK"
                    detail = "Packet #\(idx) ACKed in 1.2ms"
                } else {
                    level = "INFO"
                    detail = String(format: "Stream sample seq=%02d val=%.3f", idx, 20.0 + Double(idx) * 0.13)
                }
                burst.append(String(format: "[BURST %02d/50] %@: %@\r\n", idx, level, detail))
            }
            emitText(burst)

        case "ERR":
            let errLines = [
                "ERROR: I2C bus timeout on 0x48 (SDA stuck low after STOP condition)",
                "  [DIAG] I2C1_ISR=0x00008010 (BUSY|NACKF) | Bus recovery clock pulses: 9",
                "  [HINT] Check pull-up resistors (4.7k) on PB6/PB7 or run RESET"
            ]
            emitText(errLines.joined(separator: "\r\n") + "\r\n")

        case "HEX":
            // Emit a binary telemetry packet: AA 55 02 04 <tempHi> <tempLo> <vccHi> <vccLo> <xor>
            var frame: [UInt8] = [0xAA, 0x55, 0x02, 0x04, 0x09, 0xB5, 0x0C, 0xE4]
            let checksum = frame.reduce(0, ^)
            frame.append(checksum)
            emitData(Data(frame))

        case "RESET":
            stateLock.withLock { state in
                state.bootDate = Date()
                state.tickCount = 0
                state.rxLineBuffer = ""
            }
            emitText("[INFO] Soft reset requested — rebooting MCU...\r\n")
            emitBootBanner()

        default:
            emitText("ERR: Unknown command '\(normalized)' (type HELP)\r\n")
        }
    }

    private func handleBinaryFrame(_ payload: Data) {
        guard isOpen else { return }
        let lenByte = UInt8(truncatingIfNeeded: payload.count)
        let payloadXor = payload.reduce(UInt8(0), ^)
        let xorByte: UInt8 = 0xAA ^ 0x55 ^ 0x81 ^ lenByte ^ payloadXor
        let ackFrame = Data([0xAA, 0x55, 0x81, lenByte, xorByte])
        emitData(ackFrame)
    }

    private func emitText(_ text: String) {
        emitData(Data(text.utf8))
    }

    private func emitData(_ data: Data) {
        let callback = stateLock.withLock { state -> (@Sendable (Data) -> Void)? in
            state.isOpen ? state.onReceive : nil
        }
        callback?(data)
    }

    // MARK: - Helpers

    /// Returns `true` when `data` contains non-ASCII or control bytes outside CR/LF/TAB.
    private static func isBinaryPayload(_ data: Data) -> Bool {
        for byte in data {
            if byte == 0x09 || byte == 0x0A || byte == 0x0D {
                continue
            }
            if byte < 0x20 || byte >= 0x7F {
                return true
            }
        }
        return false
    }
}
