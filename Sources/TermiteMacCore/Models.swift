import Foundation

// MARK: - Serial Port Configuration

public enum Parity: String, CaseIterable, Codable, Sendable, Identifiable {
    case none = "None"
    case odd = "Odd"
    case even = "Even"

    public var id: String { rawValue }
    public var shortCode: String {
        switch self {
        case .none: return "N"
        case .odd: return "O"
        case .even: return "E"
        }
    }
}

public enum StopBits: Int, CaseIterable, Codable, Sendable, Identifiable {
    case one = 1
    case two = 2

    public var id: Int { rawValue }
    public var label: String { "\(rawValue)" }
}

public enum DataBits: Int, CaseIterable, Codable, Sendable, Identifiable {
    case five = 5
    case six = 6
    case seven = 7
    case eight = 8

    public var id: Int { rawValue }
    public var label: String { "\(rawValue)" }
}

public enum FlowControl: String, CaseIterable, Codable, Sendable, Identifiable {
    case none = "None"
    case rtsCts = "RTS/CTS"
    case xonXoff = "XON/XOFF"

    public var id: String { rawValue }
}

public enum LineEnding: String, CaseIterable, Codable, Sendable, Identifiable {
    case crlf = "CR+LF"
    case lf = "LF"
    case cr = "CR"
    case none = "None"

    public var id: String { rawValue }

    public var bytes: [UInt8] {
        switch self {
        case .crlf: return [0x0D, 0x0A]
        case .lf: return [0x0A]
        case .cr: return [0x0D]
        case .none: return []
        }
    }

    public var stringValue: String {
        switch self {
        case .crlf: return "\r\n"
        case .lf: return "\n"
        case .cr: return "\r"
        case .none: return ""
        }
    }
}

public struct SerialConfig: Codable, Equatable, Sendable {
    public var baudRate: Int
    public var dataBits: DataBits
    public var parity: Parity
    public var stopBits: StopBits
    public var flowControl: FlowControl
    public var dtrOnConnect: Bool
    public var rtsOnConnect: Bool
    public var localEcho: Bool
    public var autoReconnect: Bool

    public static let standardBaudRates: [Int] = [
        300, 1200, 2400, 4800, 9600, 14400, 19200, 38400,
        57600, 74880, 115200, 230400, 250000, 460800, 500000,
        921600, 1000000, 1500000, 2000000
    ]

    public init(
        baudRate: Int = 115200,
        dataBits: DataBits = .eight,
        parity: Parity = .none,
        stopBits: StopBits = .one,
        flowControl: FlowControl = .none,
        dtrOnConnect: Bool = true,
        rtsOnConnect: Bool = true,
        localEcho: Bool = true,
        autoReconnect: Bool = true
    ) {
        self.baudRate = baudRate
        self.dataBits = dataBits
        self.parity = parity
        self.stopBits = stopBits
        self.flowControl = flowControl
        self.dtrOnConnect = dtrOnConnect
        self.rtsOnConnect = rtsOnConnect
        self.localEcho = localEcho
        self.autoReconnect = autoReconnect
    }

    public var summary: String {
        "\(baudRate) \(dataBits.rawValue)\(parity.shortCode)\(stopBits.rawValue)"
    }
}

// MARK: - Serial Port Descriptor

public struct SerialPortInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let displayName: String
    public let vendorName: String?
    public let productName: String?
    public let serialNumber: String?
    public let vendorID: Int?
    public let productID: Int?
    public let isSimulated: Bool

    public init(
        path: String,
        name: String,
        displayName: String? = nil,
        vendorName: String? = nil,
        productName: String? = nil,
        serialNumber: String? = nil,
        vendorID: Int? = nil,
        productID: Int? = nil,
        isSimulated: Bool = false
    ) {
        self.path = path
        self.name = name
        if let displayName {
            self.displayName = displayName
        } else if let productName, !productName.isEmpty {
            self.displayName = "\(name) — \(productName)"
        } else {
            self.displayName = name
        }
        self.vendorName = vendorName
        self.productName = productName
        self.serialNumber = serialNumber
        self.vendorID = vendorID
        self.productID = productID
        self.isSimulated = isSimulated
    }

    public static let demoSimulator = SerialPortInfo(
        path: "sim://demo-mcu",
        name: "Demo MCU Simulator",
        displayName: "Demo MCU Simulator (Virtual)",
        vendorName: "TermiteMac",
        productName: "Virtual Embedded Sensor Node",
        serialNumber: "SIM-0001",
        isSimulated: true
    )
}

// MARK: - Log Entry & Analyzer Models

public enum LogDirection: String, Codable, Sendable {
    case rx = "RX"
    case tx = "TX"
    case system = "SYS"
}

public struct LogEntry: Identifiable, Sendable, Equatable {
    public let id: UInt64
    public let timestamp: Date
    public let direction: LogDirection
    public let rawBytes: Data
    public let text: String
    public let isCompleteLine: Bool

    public init(
        id: UInt64,
        timestamp: Date = Date(),
        direction: LogDirection,
        rawBytes: Data,
        text: String,
        isCompleteLine: Bool = true
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.rawBytes = rawBytes
        self.text = text
        self.isCompleteLine = isCompleteLine
    }
}

public enum FilterMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case highlight = "Highlight"
    case include = "Only Matching"
    case exclude = "Exclude Matching"

    public var id: String { rawValue }
}

public enum HighlightColorTag: String, CaseIterable, Codable, Sendable, Identifiable {
    case red = "Red"
    case orange = "Orange"
    case yellow = "Yellow"
    case green = "Green"
    case cyan = "Cyan"
    case purple = "Purple"

    public var id: String { rawValue }
}

public struct HighlightRule: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var pattern: String
    public var isRegex: Bool
    public var isCaseSensitive: Bool
    public var color: HighlightColorTag
    public var isEnabled: Bool
    public var label: String

    public init(
        id: UUID = UUID(),
        label: String,
        pattern: String,
        isRegex: Bool = true,
        isCaseSensitive: Bool = false,
        color: HighlightColorTag = .red,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.label = label
        self.pattern = pattern
        self.isRegex = isRegex
        self.isCaseSensitive = isCaseSensitive
        self.color = color
        self.isEnabled = isEnabled
    }

    public static let defaults: [HighlightRule] = [
        HighlightRule(label: "ERROR", pattern: #"\b(ERR(OR)?|FAIL(ED)?|FATAL|PANIC|FAULT|CRIT(ICAL)?)\b"#, isRegex: true, isCaseSensitive: false, color: .red, isEnabled: true),
        HighlightRule(label: "WARN", pattern: #"\b(WARN(ING)?|TIMEOUT|RETRY)\b"#, isRegex: true, isCaseSensitive: false, color: .orange, isEnabled: true),
        HighlightRule(label: "OK", pattern: #"\b(OK|PASS(ED)?|READY|CONNECTED|SUCCESS)\b"#, isRegex: true, isCaseSensitive: false, color: .green, isEnabled: true),
        HighlightRule(label: "INFO", pattern: #"\b(INFO|BOOT|INIT)\b"#, isRegex: true, isCaseSensitive: false, color: .cyan, isEnabled: false)
    ]
}

public struct QuickMacro: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var payload: String
    public var isHex: Bool
    public var lineEnding: LineEnding

    public init(
        id: UUID = UUID(),
        title: String,
        payload: String,
        isHex: Bool = false,
        lineEnding: LineEnding = .crlf
    ) {
        self.id = id
        self.title = title
        self.payload = payload
        self.isHex = isHex
        self.lineEnding = lineEnding
    }

    public static let defaults: [QuickMacro] = [
        QuickMacro(title: "AT", payload: "AT"),
        QuickMacro(title: "STATUS", payload: "STATUS"),
        QuickMacro(title: "HELP", payload: "HELP"),
        QuickMacro(title: "RESET", payload: "RESET"),
        QuickMacro(title: "PING (HEX)", payload: "AA 55 01 00 56", isHex: true, lineEnding: .none)
    ]
}

public struct FilterQuery: Equatable, Sendable {
    public var searchText: String
    public var mode: FilterMode
    public var isRegex: Bool
    public var isCaseSensitive: Bool
    public var directionFilter: Set<LogDirection>

    public init(
        searchText: String = "",
        mode: FilterMode = .highlight,
        isRegex: Bool = false,
        isCaseSensitive: Bool = false,
        directionFilter: Set<LogDirection> = [.rx, .tx, .system]
    ) {
        self.searchText = searchText
        self.mode = mode
        self.isRegex = isRegex
        self.isCaseSensitive = isCaseSensitive
        self.directionFilter = directionFilter
    }
}

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(port: SerialPortInfo, config: SerialConfig)
    case reconnecting(port: SerialPortInfo, attempt: Int)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

public enum TerminalTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case classicTermite = "Classic Termite"
    case darkTerminal = "Dark"
    case system = "System"

    public var id: String { rawValue }
}

public enum DisplayMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case text = "Text"
    case hex = "Hex"
    case split = "Hex + ASCII"

    public var id: String { rawValue }
}
