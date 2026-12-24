import AppKit
import Foundation
import Observation
import os
import TermiteMacCore
import UniformTypeIdentifiers

// MARK: - Settings Tab

enum SettingsTab: String, CaseIterable, Identifiable {
    case serial = "Serial Port"
    case appearance = "Appearance"
    case rules = "Highlight Rules"
    case macros = "Quick Macros"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .serial: return "cable.connector"
        case .appearance: return "paintbrush"
        case .rules: return "highlighter"
        case .macros: return "bolt.horizontal"
        }
    }
}

// MARK: - Thread-Safe RX Intake Buffer

private final class PendingRXBuffer: @unchecked Sendable {
    private struct Storage {
        var lines: [AssembledLine] = []
        var rawByteCount: UInt64 = 0
    }

    private let lock = OSAllocatedUnfairLock<Storage>(initialState: Storage())

    func enqueue(lines: [AssembledLine], rawByteCount: UInt64) {
        lock.withLock { storage in
            if !lines.isEmpty {
                storage.lines.append(contentsOf: lines)
            }
            storage.rawByteCount &+= rawByteCount
        }
    }

    func drain() -> (lines: [AssembledLine], rawByteCount: UInt64) {
        lock.withLock { storage in
            let drainedLines = storage.lines
            let drainedBytes = storage.rawByteCount
            storage.lines.removeAll(keepingCapacity: true)
            storage.rawByteCount = 0
            return (drainedLines, drainedBytes)
        }
    }

    func clear() {
        lock.withLock { storage in
            storage.lines.removeAll(keepingCapacity: false)
            storage.rawByteCount = 0
        }
    }
}

// MARK: - Terminal ViewModel

@MainActor
@Observable
final class TerminalViewModel {

    // MARK: - Persistence Keys

    private enum DefaultsKey {
        static let serialConfig = "TermiteMac.SerialConfig"
        static let selectedPortPath = "TermiteMac.SelectedPortPath"
        static let theme = "TermiteMac.Theme"
        static let fontSize = "TermiteMac.FontSize"
        static let displayMode = "TermiteMac.DisplayMode"
        static let showTimestamps = "TermiteMac.ShowTimestamps"
        static let stripANSI = "TermiteMac.StripANSI"
        static let wordWrap = "TermiteMac.WordWrap"
        static let maxBufferLines = "TermiteMac.MaxBufferLines"
        static let lineEnding = "TermiteMac.LineEnding"
        static let hexSendMode = "TermiteMac.HexSendMode"
        static let showMacrosBar = "TermiteMac.ShowMacrosBar"
        static let autocompleteEnabled = "TermiteMac.AutocompleteEnabled"
        static let highlightRules = "TermiteMac.HighlightRules"
        static let macros = "TermiteMac.QuickMacros"
    }

    // MARK: - Serial Ports & Connection State

    var availablePorts: [SerialPortInfo] = []
    var selectedPortPath: String = SerialPortInfo.demoSimulator.path {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(selectedPortPath, forKey: DefaultsKey.selectedPortPath)
        }
    }
    var connectionState: ConnectionState = .disconnected

    var config: SerialConfig = SerialConfig() {
        didSet {
            guard !isInitializing else { return }
            persistJSON(config, forKey: DefaultsKey.serialConfig)
        }
    }

    // Modem lines
    var dtrEnabled: Bool = true
    var rtsEnabled: Bool = true
    var ctsActive: Bool = false
    var dsrActive: Bool = false
    var dcdActive: Bool = false

    // MARK: - Display & Appearance Preferences

    var theme: TerminalTheme = .classicTermite {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: DefaultsKey.theme)
            triggerFullRebuild()
        }
    }

    var fontSize: CGFloat = 12.5 {
        didSet {
            let clamped = min(24, max(9, fontSize))
            if clamped != fontSize {
                fontSize = clamped
                return
            }
            guard !isInitializing else { return }
            UserDefaults.standard.set(Double(fontSize), forKey: DefaultsKey.fontSize)
            triggerFullRebuild()
        }
    }

    var displayMode: DisplayMode = .text {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(displayMode.rawValue, forKey: DefaultsKey.displayMode)
            triggerFullRebuild()
        }
    }

    var showTimestamps: Bool = true {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(showTimestamps, forKey: DefaultsKey.showTimestamps)
            triggerFullRebuild()
        }
    }

    var stripANSI: Bool = true {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(stripANSI, forKey: DefaultsKey.stripANSI)
            triggerFullRebuild()
        }
    }

    var wordWrap: Bool = true {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(wordWrap, forKey: DefaultsKey.wordWrap)
            triggerFullRebuild()
        }
    }

    var maxBufferLines: Int = 25_000 {
        didSet {
            let clamped = min(100_000, max(1_000, maxBufferLines))
            if clamped != maxBufferLines {
                maxBufferLines = clamped
                return
            }
            guard !isInitializing else { return }
            UserDefaults.standard.set(maxBufferLines, forKey: DefaultsKey.maxBufferLines)
            trimBufferIfNeeded()
        }
    }

    // MARK: - Stream & Scroll State

    var isPaused: Bool = false {
        didSet {
            if !isPaused {
                flushPausedEntries()
            }
        }
    }
    var pausedBufferedCount: Int = 0
    var isAutoScrollEnabled: Bool = true

    // MARK: - Filter & Highlight Analyzer

    var showFilterBar: Bool = false
    var filterFocusToken: UInt64 = 0

    var filterQuery: FilterQuery = FilterQuery() {
        didSet {
            guard !isInitializing, oldValue != filterQuery else { return }
            regexError = analyzer.validateQuery(filterQuery)
            activeMatchIndex = 0
            rebuildVisibleEntries()
        }
    }

    var regexError: String? = nil

    var highlightRules: [HighlightRule] = HighlightRule.defaults {
        didSet {
            guard !isInitializing else { return }
            persistJSON(highlightRules, forKey: DefaultsKey.highlightRules)
            triggerFullRebuild()
            recomputeStats()
        }
    }

    var activeMatchIndex: Int = 0
    var stats: LogStats = LogStats()
    var throughputBytesPerSec: Double = 0

    // MARK: - Command Transmit & Macros

    var commandInput: String = ""

    var hexSendMode: Bool = false {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(hexSendMode, forKey: DefaultsKey.hexSendMode)
        }
    }

    var lineEnding: LineEnding = .crlf {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(lineEnding.rawValue, forKey: DefaultsKey.lineEnding)
        }
    }

    var showMacrosBar: Bool = false {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(showMacrosBar, forKey: DefaultsKey.showMacrosBar)
        }
    }

    var autocompleteEnabled: Bool = true {
        didSet {
            guard !isInitializing else { return }
            UserDefaults.standard.set(autocompleteEnabled, forKey: DefaultsKey.autocompleteEnabled)
        }
    }

    private(set) var learnedHistoryVersion: UInt64 = 0

    var macros: [QuickMacro] = QuickMacro.defaults {
        didSet {
            guard !isInitializing else { return }
            persistJSON(macros, forKey: DefaultsKey.macros)
        }
    }

    // MARK: - Recording, Offline Log & UI Sheets

    var isRecording: Bool = false
    var recordingURL: URL? = nil
    var recordingBytesWritten: UInt64 = 0
    var openedFileURL: URL? = nil

    var showSettingsSheet: Bool = false
    var settingsInitialTab: SettingsTab = .serial
    var showAboutSheet: Bool = false
    var showClearConfirmation: Bool = false
    var lastErrorBanner: String? = nil

    // MARK: - Log Storage & TextView Render Tokens

    private(set) var allEntries: [LogEntry] = []
    private(set) var visibleEntries: [LogEntry] = []

    /// Incremented whenever TerminalTextView must rebuild its entire NSTextStorage.
    private(set) var fullRebuildToken: UInt64 = 0
    /// Incremented whenever new entries are ready for O(batch) incremental append.
    private(set) var appendBatchToken: UInt64 = 0
    /// Incremented to scroll TerminalTextView to the bottom.
    private(set) var scrollToBottomToken: UInt64 = 0
    /// Incremented to scroll TerminalTextView to `activeMatchIndex`.
    private(set) var navigateMatchToken: UInt64 = 0

    @ObservationIgnored private var pendingVisualEntries: [LogEntry] = []
    @ObservationIgnored private var pausedEntries: [LogEntry] = []

    // MARK: - Internal Engine & Services

    @ObservationIgnored let analyzer = LogAnalyzer()
    @ObservationIgnored let commandHistory = CommandHistory(maxCount: 200)
    @ObservationIgnored private let lineAssembler = LineAssembler(maxLineLength: 8192)
    @ObservationIgnored private let liveLogWriter = LiveLogWriter(flushInterval: 1.0)
    @ObservationIgnored private let pendingRX = PendingRXBuffer()
    @ObservationIgnored private var portMonitor: SerialPortMonitor?
    @ObservationIgnored private var transport: (any SerialTransport)?
    @ObservationIgnored private var isUserInitiatedDisconnect = false
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTargetPort: SerialPortInfo?
    @ObservationIgnored private var flushTimer: Timer?
    @ObservationIgnored private var nextEntryID: UInt64 = 1
    @ObservationIgnored private var rxByteTotal: UInt64 = 0
    @ObservationIgnored private var txByteTotal: UInt64 = 0
    @ObservationIgnored private var throughputWindowBytes: UInt64 = 0
    @ObservationIgnored private var lastThroughputTick: Date = Date()
    @ObservationIgnored private var lastModemPollTick: Date = .distantPast
    @ObservationIgnored private var isInitializing = true

    // MARK: - Computed Helpers

    var physicalPorts: [SerialPortInfo] {
        availablePorts.filter { !$0.isSimulated }
    }

    var selectedPort: SerialPortInfo? {
        availablePorts.first(where: { $0.path == selectedPortPath })
            ?? (selectedPortPath == SerialPortInfo.demoSimulator.path ? .demoSimulator : nil)
    }

    var isConnected: Bool {
        connectionState.isConnected
    }

    var isConnectingOrReconnecting: Bool {
        switch connectionState {
        case .connecting, .reconnecting: return true
        default: return false
        }
    }

    var hexInputError: String? {
        guard hexSendMode else { return nil }
        let trimmed = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            _ = try HexFormatter.parseHexString(trimmed)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    var canSendCurrentCommand: Bool {
        guard isConnected else { return false }
        if hexSendMode {
            let trimmed = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && hexInputError == nil
        }
        return !commandInput.isEmpty || lineEnding != .none
    }

    var hasActiveFilter: Bool {
        !filterQuery.searchText.isEmpty || filterQuery.directionFilter.count < 3
    }

    var connectionBadgeTitle: String {
        switch connectionState {
        case .connected(let port, let cfg):
            return "\(port.name) • \(cfg.summary)"
        case .connecting:
            return "Connecting…"
        case .reconnecting(let port, let attempt):
            return "Reconnecting \(port.name) (#\(attempt))…"
        case .error:
            return "Error • \(config.summary)"
        case .disconnected:
            let portLabel = selectedPort?.name ?? "No Port"
            return "\(portLabel) • \(config.summary)"
        }
    }

    var statusBarConnectionText: String {
        switch connectionState {
        case .connected(let port, let cfg):
            return "Connected: \(port.path) (\(cfg.summary))"
        case .connecting:
            return "Opening serial port…"
        case .reconnecting(let port, let attempt):
            return "Waiting for \(port.name) — retry #\(attempt)"
        case .error(let msg):
            return "Error: \(msg)"
        case .disconnected:
            if let fileURL = openedFileURL {
                return "Offline Log: \(fileURL.lastPathComponent)"
            }
            return "Disconnected"
        }
    }

    // MARK: - Initialization & Lifecycle

    init() {
        loadPersistedSettings()
        isInitializing = false
        setupPortMonitor()
        startFlushTimer()
        handleLaunchArguments()
    }

    func shutdown() {
        flushTimer?.invalidate()
        flushTimer = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        isUserInitiatedDisconnect = true
        transport?.close()
        transport = nil
        portMonitor?.stop()
        portMonitor = nil
        if liveLogWriter.isRecording {
            liveLogWriter.stop()
        }
        try? commandHistory.save()
    }

    private func handleLaunchArguments() {
        let args = CommandLine.arguments
        if let openIndex = args.firstIndex(of: "--open"), openIndex + 1 < args.count {
            let path = args[openIndex + 1]
            let url = URL(fileURLWithPath: path)
            Task { @MainActor in
                self.loadLogFile(from: url)
            }
            return
        }

        if args.contains("--demo") {
            Task { @MainActor in
                self.connectToDemo()
            }
        }
    }

    // MARK: - Port Discovery

    private func setupPortMonitor() {
        let initial = SerialPortDiscovery.discoverPorts(includeSimulator: false)
        applyDiscoveredPorts(initial)

        let monitor = SerialPortMonitor(includeSimulator: false) { [weak self] ports in
            Task { @MainActor [weak self] in
                self?.handlePortsChanged(ports)
            }
        }
        portMonitor = monitor
        monitor.start(emitInitial: false)
    }

    func refreshPorts() {
        portMonitor?.refreshNow()
    }

    private func applyDiscoveredPorts(_ ports: [SerialPortInfo]) {
        availablePorts = ports
        // Never silently restore or auto-select the virtual simulator on launch.
        if selectedPortPath == SerialPortInfo.demoSimulator.path || !ports.contains(where: { $0.path == selectedPortPath }) {
            selectedPortPath = ports.first(where: { !$0.isSimulated })?.path ?? ""
        }
    }

    private func handlePortsChanged(_ ports: [SerialPortInfo]) {
        availablePorts = ports

        // Auto-select a newly plugged-in device if nothing is currently selected or connected.
        if selectedPortPath.isEmpty && !isConnected, let firstDevice = ports.first(where: { !$0.isSimulated }) {
            selectedPortPath = firstDevice.path
        } else if !isConnected && selectedPortPath != SerialPortInfo.demoSimulator.path && !ports.contains(where: { $0.path == selectedPortPath }) {
            selectedPortPath = ports.first(where: { !$0.isSimulated })?.path ?? ""
        }

        // If waiting for a disconnected port to reappear, reconnect immediately once detected.
        if case .reconnecting(let targetPort, _) = connectionState,
           ports.contains(where: { $0.path == targetPort.path }) {
            attemptReconnectNow(port: targetPort)
        }
    }

    // MARK: - Serial Connection Control

    func toggleConnection() {
        switch connectionState {
        case .connected, .connecting, .reconnecting:
            disconnect()
        case .disconnected, .error:
            connect()
        }
    }

    func connectToDemo() {
        selectedPortPath = SerialPortInfo.demoSimulator.path
        if isConnected || isConnectingOrReconnecting {
            disconnect(silent: true)
        }
        connect()
    }

    func selectPort(path: String) {
        guard path != selectedPortPath else { return }
        let wasActive = isConnected || isConnectingOrReconnecting
        selectedPortPath = path
        if wasActive {
            disconnect(silent: true)
            connect()
        }
    }

    func updateBaudRate(_ baudRate: Int) {
        guard baudRate > 0, baudRate != config.baudRate else { return }
        config.baudRate = baudRate
        if isConnected {
            reconfigureActiveConnection()
        }
    }

    func applyUpdatedConfig() {
        if isConnected {
            reconfigureActiveConnection()
        }
    }

    func connect() {
        guard let port = selectedPort else {
            lastErrorBanner = "No serial port selected."
            return
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectTargetPort = nil
        isUserInitiatedDisconnect = false
        lastErrorBanner = nil
        openedFileURL = nil

        if let existing = transport {
            existing.onReceive = nil
            existing.onDisconnect = nil
            existing.close()
            transport = nil
        }

        lineAssembler.reset()
        pendingRX.clear()
        connectionState = .connecting

        let newTransport = SerialTransportFactory.makeTransport(for: port)
        let assembler = self.lineAssembler
        let rxBuffer = self.pendingRX

        newTransport.onReceive = { data in
            let assembled = assembler.append(data, timestamp: Date())
            rxBuffer.enqueue(lines: assembled, rawByteCount: UInt64(data.count))
        }

        newTransport.onDisconnect = { [weak self] reason in
            Task { @MainActor [weak self] in
                self?.handleUnexpectedDisconnect(port: port, reason: reason)
            }
        }

        do {
            try newTransport.open(path: port.path, config: config)
            transport = newTransport
            connectionState = .connected(port: port, config: config)
            dtrEnabled = config.dtrOnConnect
            rtsEnabled = config.rtsOnConnect
            pollModemLines()
            appendSystemMessage("Connected to \(port.displayName) (\(config.summary))")
        } catch {
            newTransport.onReceive = nil
            newTransport.onDisconnect = nil
            newTransport.close()
            let message = error.localizedDescription
            connectionState = .error(message)
            lastErrorBanner = message
            appendSystemMessage("Connection failed: \(message)")
        }
    }

    func disconnect(silent: Bool = false) {
        isUserInitiatedDisconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectTargetPort = nil

        let wasConnected = isConnected
        let previousPortName: String? = {
            if case .connected(let port, _) = connectionState { return port.name }
            if case .reconnecting(let port, _) = connectionState { return port.name }
            return nil
        }()

        flushPendingRX(forceFlushPartial: true)

        if let active = transport {
            active.onReceive = nil
            active.onDisconnect = nil
            active.close()
            transport = nil
        }

        lineAssembler.reset()
        pendingRX.clear()
        connectionState = .disconnected
        ctsActive = false
        dsrActive = false
        dcdActive = false
        throughputBytesPerSec = 0

        if !silent && (wasConnected || previousPortName != nil) {
            appendSystemMessage("Disconnected from \(previousPortName ?? "serial port")")
        }
    }

    private func reconfigureActiveConnection() {
        guard case .connected(let port, _) = connectionState else { return }
        disconnect(silent: true)
        selectedPortPath = port.path
        connect()
    }

    private func handleUnexpectedDisconnect(port: SerialPortInfo, reason: String?) {
        guard !isUserInitiatedDisconnect else { return }

        flushPendingRX(forceFlushPartial: true)
        transport?.onReceive = nil
        transport?.onDisconnect = nil
        transport?.close()
        transport = nil
        ctsActive = false
        dsrActive = false
        dcdActive = false
        throughputBytesPerSec = 0

        let detail = reason ?? "Device disconnected unexpectedly."
        appendSystemMessage("Port lost (\(port.name)): \(detail)")

        if config.autoReconnect && !port.isSimulated {
            startAutoReconnect(for: port)
        } else {
            connectionState = .disconnected
        }
    }

    private func startAutoReconnect(for port: SerialPortInfo) {
        reconnectTask?.cancel()
        reconnectTargetPort = port
        connectionState = .reconnecting(port: port, attempt: 1)
        appendSystemMessage("Auto-reconnect enabled — waiting for \(port.name) to reappear…")

        reconnectTask = Task { @MainActor [weak self] in
            var attempt = 1
            while !Task.isCancelled {
                guard let self else { return }
                let delaySec = min(3.0, 0.8 + Double(attempt - 1) * 0.4)
                try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                if Task.isCancelled { return }
                guard case .reconnecting(let target, _) = self.connectionState, target.path == port.path else {
                    return
                }

                if FileManager.default.fileExists(atPath: port.path) {
                    if self.tryReconnectOnce(port: port) {
                        return
                    }
                }
                attempt += 1
                self.connectionState = .reconnecting(port: port, attempt: attempt)
            }
        }
    }

    private func attemptReconnectNow(port: SerialPortInfo) {
        guard case .reconnecting(let target, _) = connectionState, target.path == port.path else { return }
        _ = tryReconnectOnce(port: port)
    }

    @discardableResult
    private func tryReconnectOnce(port: SerialPortInfo) -> Bool {
        let newTransport = SerialTransportFactory.makeTransport(for: port)
        let assembler = self.lineAssembler
        let rxBuffer = self.pendingRX

        newTransport.onReceive = { data in
            let assembled = assembler.append(data, timestamp: Date())
            rxBuffer.enqueue(lines: assembled, rawByteCount: UInt64(data.count))
        }
        newTransport.onDisconnect = { [weak self] reason in
            Task { @MainActor [weak self] in
                self?.handleUnexpectedDisconnect(port: port, reason: reason)
            }
        }

        do {
            try newTransport.open(path: port.path, config: config)
            reconnectTask?.cancel()
            reconnectTask = nil
            reconnectTargetPort = nil
            isUserInitiatedDisconnect = false
            lineAssembler.reset()
            pendingRX.clear()
            transport = newTransport
            connectionState = .connected(port: port, config: config)
            dtrEnabled = config.dtrOnConnect
            rtsEnabled = config.rtsOnConnect
            pollModemLines()
            appendSystemMessage("Reconnected to \(port.displayName) (\(config.summary))")
            return true
        } catch {
            newTransport.onReceive = nil
            newTransport.onDisconnect = nil
            newTransport.close()
            return false
        }
    }

    // MARK: - Modem Control Lines

    func toggleDTR() {
        guard isConnected, let transport else { return }
        let next = !dtrEnabled
        do {
            try transport.setDTR(next)
            dtrEnabled = next
        } catch {
            lastErrorBanner = "Failed to set DTR: \(error.localizedDescription)"
        }
    }

    func toggleRTS() {
        guard isConnected, let transport else { return }
        let next = !rtsEnabled
        do {
            try transport.setRTS(next)
            rtsEnabled = next
        } catch {
            lastErrorBanner = "Failed to set RTS: \(error.localizedDescription)"
        }
    }

    private func pollModemLines() {
        guard isConnected, let transport else { return }
        let lines = transport.getModemLines()
        dtrEnabled = lines.dtr
        rtsEnabled = lines.rts
        ctsActive = lines.cts
        dsrActive = lines.dsr
        dcdActive = lines.dcd
    }

    // MARK: - Command Transmit & History

    func sendCurrentCommand() {
        guard isConnected else { return }

        let rawInput = commandInput
        if hexSendMode {
            let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            do {
                let bytes = try HexFormatter.parseHexString(trimmed)
                guard !bytes.isEmpty else { return }
                let displayText = HexFormatter.formatHexBytes(bytes)
                try transmit(data: bytes, echoText: displayText)
                commandHistory.record(trimmed)
                try? commandHistory.save()
                learnedHistoryVersion &+= 1
                commandInput = ""
            } catch {
                lastErrorBanner = error.localizedDescription
            }
        } else {
            let payloadText = rawInput
            guard !payloadText.isEmpty || lineEnding != .none else { return }
            var data = Data(payloadText.utf8)
            data.append(contentsOf: lineEnding.bytes)
            do {
                try transmit(data: data, echoText: payloadText)
                if !payloadText.isEmpty {
                    commandHistory.record(payloadText)
                    try? commandHistory.save()
                    learnedHistoryVersion &+= 1
                }
                commandInput = ""
            } catch {
                lastErrorBanner = error.localizedDescription
            }
        }
    }

    func sendMacro(_ macro: QuickMacro) {
        guard isConnected else {
            lastErrorBanner = "Connect to a serial port before sending a macro."
            return
        }

        if macro.isHex {
            do {
                var data = try HexFormatter.parseHexString(macro.payload)
                data.append(contentsOf: macro.lineEnding.bytes)
                let echoText = HexFormatter.formatHexBytes(data)
                try transmit(data: data, echoText: echoText)
            } catch {
                lastErrorBanner = "Invalid HEX macro '\(macro.title)': \(error.localizedDescription)"
            }
        } else {
            var data = Data(macro.payload.utf8)
            data.append(contentsOf: macro.lineEnding.bytes)
            do {
                try transmit(data: data, echoText: macro.payload)
            } catch {
                lastErrorBanner = "Failed to send macro '\(macro.title)': \(error.localizedDescription)"
            }
        }
    }

    private func transmit(data: Data, echoText: String) throws {
        guard let transport, isConnected else {
            throw SerialPortError.notOpen
        }

        let written = try transport.write(data)
        txByteTotal &+= UInt64(max(0, written))
        throughputWindowBytes &+= UInt64(max(0, written))

        if config.localEcho {
            let entry = makeEntry(
                direction: .tx,
                rawBytes: data,
                text: echoText,
                timestamp: Date(),
                isCompleteLine: true
            )
            ingestEntries([entry])
        } else {
            stats = LogStats(
                totalLines: stats.totalLines,
                visibleLines: stats.visibleLines,
                rxBytes: rxByteTotal,
                txBytes: txByteTotal,
                errorCount: stats.errorCount,
                warnCount: stats.warnCount,
                searchMatchCount: stats.searchMatchCount
            )
        }
    }

    var currentSuggestion: CommandSuggestion? {
        _ = learnedHistoryVersion
        guard autocompleteEnabled, !commandInput.isEmpty else { return nil }
        return commandHistory.suggestCompletion(for: commandInput)
    }

    var learnedCommandCount: Int {
        _ = learnedHistoryVersion
        return commandHistory.learnedCommandCount
    }

    func acceptCurrentSuggestion() {
        guard let suggestion = currentSuggestion else { return }
        commandInput = suggestion.fullText
        commandHistory.resetNavigation()
    }

    func clearLearnedCommands() {
        commandHistory.clear()
        try? commandHistory.save()
        learnedHistoryVersion &+= 1
    }

    func historyUp() {
        if let previous = commandHistory.up(currentInput: commandInput) {
            commandInput = previous
        }
    }

    func historyDown() {
        if let next = commandHistory.down() {
            commandInput = next
        }
    }

    func resetHistoryNavigation() {
        commandHistory.resetNavigation()
    }

    // MARK: - High-Throughput RX Coalescing (~30fps)

    private func startFlushTimer() {
        let timer = Timer(timeInterval: 0.033, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onFlushTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        flushTimer = timer
    }

    private func onFlushTick() {
        flushPendingRX(forceFlushPartial: false)

        let now = Date()
        let elapsed = now.timeIntervalSince(lastThroughputTick)
        if elapsed >= 0.5 {
            throughputBytesPerSec = Double(throughputWindowBytes) / elapsed
            throughputWindowBytes = 0
            lastThroughputTick = now
        }

        if isRecording {
            recordingBytesWritten = liveLogWriter.bytesWritten
        }

        if isConnected && now.timeIntervalSince(lastModemPollTick) >= 0.5 {
            pollModemLines()
            lastModemPollTick = now
        }
    }

    private func flushPendingRX(forceFlushPartial: Bool) {
        var (assembledLines, byteCount) = pendingRX.drain()

        if forceFlushPartial {
            if let partial = lineAssembler.flushAll() {
                assembledLines.append(
                    AssembledLine(
                        text: partial.text,
                        rawBytes: partial.rawBytes,
                        timestamp: Date(),
                        isCompleteLine: false
                    )
                )
            }
        } else if let partial = lineAssembler.flushPartialIfOlderThan(0.06) {
            assembledLines.append(
                AssembledLine(
                    text: partial.text,
                    rawBytes: partial.rawBytes,
                    timestamp: Date(),
                    isCompleteLine: false
                )
            )
        }

        if byteCount > 0 {
            rxByteTotal &+= byteCount
            throughputWindowBytes &+= byteCount
        }

        if !assembledLines.isEmpty {
            let entries = assembledLines.map { line in
                makeEntry(
                    direction: .rx,
                    rawBytes: line.rawBytes,
                    text: line.text,
                    timestamp: line.timestamp,
                    isCompleteLine: line.isCompleteLine
                )
            }
            ingestEntries(entries)
        } else if byteCount > 0 {
            stats = LogStats(
                totalLines: stats.totalLines,
                visibleLines: stats.visibleLines,
                rxBytes: rxByteTotal,
                txBytes: txByteTotal,
                errorCount: stats.errorCount,
                warnCount: stats.warnCount,
                searchMatchCount: stats.searchMatchCount
            )
        }
    }

    private func makeEntry(
        direction: LogDirection,
        rawBytes: Data,
        text: String,
        timestamp: Date,
        isCompleteLine: Bool
    ) -> LogEntry {
        let id = nextEntryID
        nextEntryID &+= 1
        return LogEntry(
            id: id,
            timestamp: timestamp,
            direction: direction,
            rawBytes: rawBytes,
            text: text,
            isCompleteLine: isCompleteLine
        )
    }

    func appendSystemMessage(_ message: String) {
        let entry = makeEntry(
            direction: .system,
            rawBytes: Data(message.utf8),
            text: message,
            timestamp: Date(),
            isCompleteLine: true
        )
        ingestEntries([entry])
    }

    private func ingestEntries(_ newEntries: [LogEntry]) {
        guard !newEntries.isEmpty else { return }

        if isRecording {
            for entry in newEntries {
                liveLogWriter.append(
                    entry: entry,
                    includeTimestamp: showTimestamps,
                    displayMode: displayMode
                )
            }
            recordingBytesWritten = liveLogWriter.bytesWritten
        }

        if isPaused {
            pausedEntries.append(contentsOf: newEntries)
            if pausedEntries.count > maxBufferLines {
                pausedEntries.removeFirst(pausedEntries.count - maxBufferLines)
            }
            pausedBufferedCount = pausedEntries.count
            return
        }

        appendToActiveBuffer(newEntries)
    }

    private func flushPausedEntries() {
        guard !pausedEntries.isEmpty else {
            pausedBufferedCount = 0
            return
        }
        let batch = pausedEntries
        pausedEntries.removeAll(keepingCapacity: false)
        pausedBufferedCount = 0
        appendToActiveBuffer(batch)
    }

    private func appendToActiveBuffer(_ newEntries: [LogEntry]) {
        allEntries.append(contentsOf: newEntries)

        var didTrim = false
        if allEntries.count > maxBufferLines {
            let overflow = allEntries.count - maxBufferLines
            allEntries.removeFirst(overflow)
            didTrim = true
        }

        if didTrim {
            rebuildVisibleEntries()
            return
        }

        let matchingNew = analyzer.filter(entries: newEntries, query: filterQuery)
        if !matchingNew.isEmpty {
            visibleEntries.append(contentsOf: matchingNew)
            pendingVisualEntries.append(contentsOf: matchingNew)
            appendBatchToken &+= 1
        }

        let batchStats = analyzer.computeStats(
            allEntries: newEntries,
            visibleEntries: matchingNew,
            query: filterQuery,
            rules: highlightRules,
            rxBytes: 0,
            txBytes: 0
        )

        stats = LogStats(
            totalLines: allEntries.count,
            visibleLines: visibleEntries.count,
            rxBytes: rxByteTotal,
            txBytes: txByteTotal,
            errorCount: stats.errorCount + batchStats.errorCount,
            warnCount: stats.warnCount + batchStats.warnCount,
            searchMatchCount: stats.searchMatchCount + batchStats.searchMatchCount
        )
    }

    private func trimBufferIfNeeded() {
        if allEntries.count > maxBufferLines {
            allEntries.removeFirst(allEntries.count - maxBufferLines)
            rebuildVisibleEntries()
        }
    }

    /// Called by `TerminalTextView` Coordinator to consume newly appended lines for O(batch) append.
    func drainPendingVisualEntries() -> [LogEntry] {
        guard !pendingVisualEntries.isEmpty else { return [] }
        let batch = pendingVisualEntries
        pendingVisualEntries.removeAll(keepingCapacity: true)
        return batch
    }

    // MARK: - Filter, Rebuild & Navigation

    func rebuildVisibleEntries() {
        visibleEntries = analyzer.filter(entries: allEntries, query: filterQuery)
        pendingVisualEntries.removeAll(keepingCapacity: true)
        recomputeStats()
        if stats.searchMatchCount == 0 {
            activeMatchIndex = 0
        } else if activeMatchIndex >= stats.searchMatchCount {
            activeMatchIndex = 0
        }
        fullRebuildToken &+= 1
    }

    func triggerFullRebuild() {
        pendingVisualEntries.removeAll(keepingCapacity: true)
        fullRebuildToken &+= 1
    }

    private func recomputeStats() {
        stats = analyzer.computeStats(
            allEntries: allEntries,
            visibleEntries: visibleEntries,
            query: filterQuery,
            rules: highlightRules,
            rxBytes: rxByteTotal,
            txBytes: txByteTotal
        )
    }

    func toggleFilterBar() {
        if showFilterBar {
            showFilterBar = false
        } else {
            showFilterBar = true
            filterFocusToken &+= 1
        }
    }

    func openFilterBarAndFocus() {
        showFilterBar = true
        filterFocusToken &+= 1
    }

    func toggleDirection(_ direction: LogDirection) {
        var next = filterQuery.directionFilter
        if next.contains(direction) {
            next.remove(direction)
        } else {
            next.insert(direction)
        }
        filterQuery.directionFilter = next
    }

    func toggleHighlightRule(id: UUID) {
        guard let idx = highlightRules.firstIndex(where: { $0.id == id }) else { return }
        var updated = highlightRules
        updated[idx].isEnabled.toggle()
        highlightRules = updated
    }

    func quickFilterErrors() {
        let errorRule = highlightRules.first { $0.label.uppercased().contains("ERR") }
        let pattern = errorRule?.pattern ?? #"\b(ERR(OR)?|FAIL(ED)?|FATAL|PANIC|FAULT|CRIT(ICAL)?)\b"#
        showFilterBar = true
        if filterQuery.searchText == pattern && filterQuery.mode == .include {
            filterQuery.searchText = ""
            filterQuery.mode = .highlight
        } else {
            filterQuery.isRegex = errorRule?.isRegex ?? true
            filterQuery.isCaseSensitive = errorRule?.isCaseSensitive ?? false
            filterQuery.mode = .include
            filterQuery.searchText = pattern
        }
    }

    func quickFilterWarnings() {
        let warnRule = highlightRules.first { $0.label.uppercased().contains("WARN") }
        let pattern = warnRule?.pattern ?? #"\b(WARN(ING)?|TIMEOUT|RETRY)\b"#
        showFilterBar = true
        if filterQuery.searchText == pattern && filterQuery.mode == .include {
            filterQuery.searchText = ""
            filterQuery.mode = .highlight
        } else {
            filterQuery.isRegex = warnRule?.isRegex ?? true
            filterQuery.isCaseSensitive = warnRule?.isCaseSensitive ?? false
            filterQuery.mode = .include
            filterQuery.searchText = pattern
        }
    }

    func nextSearchMatch() {
        let count = stats.searchMatchCount
        guard count > 0 else { return }
        activeMatchIndex = (activeMatchIndex + 1) % count
        isAutoScrollEnabled = false
        navigateMatchToken &+= 1
    }

    func previousSearchMatch() {
        let count = stats.searchMatchCount
        guard count > 0 else { return }
        activeMatchIndex = (activeMatchIndex - 1 + count) % count
        isAutoScrollEnabled = false
        navigateMatchToken &+= 1
    }

    func jumpToBottom() {
        if isPaused {
            isPaused = false
        }
        isAutoScrollEnabled = true
        scrollToBottomToken &+= 1
    }

    var totalBufferedLogCount: Int {
        allEntries.count + pausedBufferedCount
    }

    var hasLogsToClear: Bool {
        totalBufferedLogCount > 0
    }

    func requestClearTerminal() {
        guard hasLogsToClear else { return }
        showClearConfirmation = true
    }

    func clearTerminal() {
        allEntries.removeAll(keepingCapacity: true)
        visibleEntries.removeAll(keepingCapacity: true)
        pendingVisualEntries.removeAll(keepingCapacity: true)
        pausedEntries.removeAll(keepingCapacity: true)
        pausedBufferedCount = 0
        rxByteTotal = 0
        txByteTotal = 0
        activeMatchIndex = 0
        openedFileURL = nil
        stats = LogStats()
        isAutoScrollEnabled = true
        fullRebuildToken &+= 1
    }

    // MARK: - Font Size Helpers

    func increaseFontSize() {
        fontSize = min(24, fontSize + 1)
    }

    func decreaseFontSize() {
        fontSize = max(9, fontSize - 1)
    }

    func resetFontSize() {
        fontSize = 12.5
    }

    // MARK: - Settings Navigation

    func openSettings(tab: SettingsTab = .serial) {
        settingsInitialTab = tab
        showSettingsSheet = true
    }

    func resetHighlightRulesToDefaults() {
        highlightRules = HighlightRule.defaults
    }

    func resetMacrosToDefaults() {
        macros = QuickMacro.defaults
    }

    // MARK: - Live Log Recording, Export & Offline Import

    func toggleRecordingWithPanel() {
        if isRecording {
            stopRecording()
            return
        }

        let panel = NSSavePanel()
        panel.title = "Record Serial Session Log"
        panel.message = "Choose a file to continuously record incoming and outgoing serial data."
        panel.nameFieldStringValue = defaultLogFilename(ext: "log")
        panel.allowedContentTypes = [UTType(filenameExtension: "log") ?? .plainText]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        startRecording(to: url)
    }

    func startRecording(to url: URL) {
        do {
            try liveLogWriter.start(url: url, append: false)
            isRecording = true
            recordingURL = url
            recordingBytesWritten = liveLogWriter.bytesWritten
            appendSystemMessage("Recording live session to \(url.lastPathComponent)")
        } catch {
            lastErrorBanner = "Failed to start recording: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        let fileName = recordingURL?.lastPathComponent ?? "log"
        let bytes = liveLogWriter.bytesWritten
        liveLogWriter.stop()
        isRecording = false
        recordingURL = nil
        recordingBytesWritten = 0
        appendSystemMessage("Stopped recording \(fileName) (\(Self.formatByteCount(bytes)))")
    }

    @discardableResult
    func exportLogWithPanel(format: ExportFormat, visibleOnly: Bool) -> Bool {
        let entries: [LogEntry]
        if visibleOnly {
            entries = visibleEntries
        } else {
            entries = pausedEntries.isEmpty ? allEntries : (allEntries + pausedEntries)
        }
        guard !entries.isEmpty else {
            lastErrorBanner = "Nothing to export — log buffer is empty."
            return false
        }

        let panel = NSSavePanel()
        panel.title = visibleOnly ? "Export Visible Log" : "Export Full Log"
        panel.nameFieldStringValue = defaultLogFilename(ext: format.fileExtension)
        if let utType = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [utType]
        }
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return false }

        do {
            try LogFileManager.exportLog(
                entries: entries,
                to: url,
                format: format,
                includeTimestamps: showTimestamps,
                displayMode: displayMode
            )
            appendSystemMessage("Exported \(entries.count) lines to \(url.lastPathComponent)")
            return true
        } catch {
            lastErrorBanner = "Export failed: \(error.localizedDescription)"
            return false
        }
    }

    func openLogFileWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Log File for Offline Analysis"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var contentTypes: [UTType] = [.plainText, .text]
        if let logType = UTType(filenameExtension: "log") {
            contentTypes.insert(logType, at: 0)
        }
        if let jsonlType = UTType(filenameExtension: "jsonl") {
            contentTypes.append(jsonlType)
        }
        panel.allowedContentTypes = contentTypes

        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadLogFile(from: url)
    }

    func loadLogFile(from url: URL) {
        do {
            let loaded = try LogFileManager.importLogFile(from: url)
            if isConnected || isConnectingOrReconnecting {
                disconnect(silent: true)
            }

            let capped: [LogEntry]
            if loaded.count > maxBufferLines {
                capped = Array(loaded.suffix(maxBufferLines))
            } else {
                capped = loaded
            }

            allEntries = capped
            nextEntryID = (capped.last?.id ?? 0) + 1
            rxByteTotal = capped.reduce(UInt64(0)) { $0 &+ ($1.direction == .rx ? UInt64($1.rawBytes.count) : 0) }
            txByteTotal = capped.reduce(UInt64(0)) { $0 &+ ($1.direction == .tx ? UInt64($1.rawBytes.count) : 0) }
            openedFileURL = url
            lastErrorBanner = nil
            isPaused = false
            pausedEntries.removeAll()
            pausedBufferedCount = 0
            isAutoScrollEnabled = false
            rebuildVisibleEntries()
        } catch {
            lastErrorBanner = "Failed to open '\(url.lastPathComponent)': \(error.localizedDescription)"
        }
    }

    func closeOfflineLog() {
        clearTerminal()
    }

    // MARK: - Formatting Utilities

    private func defaultLogFilename(ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let portTag = (selectedPort?.name ?? "serial")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "/", with: "_")
        return "termite-\(portTag)-\(stamp).\(ext)"
    }

    static func formatByteCount(_ bytes: UInt64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.2f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }

    static func formatThroughput(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1 {
            return "0 B/s"
        } else if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", bytesPerSec)
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.1f KB/s", bytesPerSec / 1024.0)
        } else {
            return String(format: "%.2f MB/s", bytesPerSec / (1024.0 * 1024.0))
        }
    }

    // MARK: - UserDefaults Persistence

    private func loadPersistedSettings() {
        let defaults = UserDefaults.standard

        if let savedConfig: SerialConfig = decodeJSON(forKey: DefaultsKey.serialConfig) {
            config = savedConfig
        }
        if let savedPort = defaults.string(forKey: DefaultsKey.selectedPortPath), !savedPort.isEmpty {
            selectedPortPath = savedPort
        }
        if let rawTheme = defaults.string(forKey: DefaultsKey.theme),
           let parsedTheme = TerminalTheme(rawValue: rawTheme) {
            theme = parsedTheme
        }
        if defaults.object(forKey: DefaultsKey.fontSize) != nil {
            fontSize = CGFloat(defaults.double(forKey: DefaultsKey.fontSize))
        }
        if let rawMode = defaults.string(forKey: DefaultsKey.displayMode),
           let parsedMode = DisplayMode(rawValue: rawMode) {
            displayMode = parsedMode
        }
        if defaults.object(forKey: DefaultsKey.showTimestamps) != nil {
            showTimestamps = defaults.bool(forKey: DefaultsKey.showTimestamps)
        }
        if defaults.object(forKey: DefaultsKey.stripANSI) != nil {
            stripANSI = defaults.bool(forKey: DefaultsKey.stripANSI)
        }
        if defaults.object(forKey: DefaultsKey.wordWrap) != nil {
            wordWrap = defaults.bool(forKey: DefaultsKey.wordWrap)
        }
        if defaults.object(forKey: DefaultsKey.maxBufferLines) != nil {
            let stored = defaults.integer(forKey: DefaultsKey.maxBufferLines)
            if stored >= 1_000 {
                maxBufferLines = min(100_000, stored)
            }
        }
        if let rawEnding = defaults.string(forKey: DefaultsKey.lineEnding),
           let parsedEnding = LineEnding(rawValue: rawEnding) {
            lineEnding = parsedEnding
        }
        if defaults.object(forKey: DefaultsKey.hexSendMode) != nil {
            hexSendMode = defaults.bool(forKey: DefaultsKey.hexSendMode)
        }
        if defaults.object(forKey: DefaultsKey.showMacrosBar) != nil {
            showMacrosBar = defaults.bool(forKey: DefaultsKey.showMacrosBar)
        }
        if defaults.object(forKey: DefaultsKey.autocompleteEnabled) != nil {
            autocompleteEnabled = defaults.bool(forKey: DefaultsKey.autocompleteEnabled)
        }
        if let savedRules: [HighlightRule] = decodeJSON(forKey: DefaultsKey.highlightRules) {
            highlightRules = savedRules
        }
        if let savedMacros: [QuickMacro] = decodeJSON(forKey: DefaultsKey.macros) {
            macros = savedMacros
        }

        try? commandHistory.load()
        learnedHistoryVersion &+= 1
    }

    private func persistJSON<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func decodeJSON<T: Decodable>(forKey key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
