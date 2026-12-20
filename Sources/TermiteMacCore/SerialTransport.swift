import Foundation

// MARK: - Serial Port Errors

/// Errors thrown by serial transport operations.
public enum SerialPortError: Error, LocalizedError, Equatable, Sendable {
    case openFailed(path: String, errno: Int32, message: String)
    case alreadyOpen
    case notOpen
    case configurationFailed(String)
    case writeFailed(Int32, String)
    case invalidPath(String)

    public var errorDescription: String? {
        switch self {
        case let .openFailed(path, code, message):
            return "Failed to open serial port '\(path)' (errno \(code)): \(message)"
        case .alreadyOpen:
            return "Serial port is already open."
        case .notOpen:
            return "Serial port is not open."
        case let .configurationFailed(reason):
            return "Failed to configure serial port: \(reason)"
        case let .writeFailed(code, message):
            return "Failed to write to serial port (errno \(code)): \(message)"
        case let .invalidPath(path):
            return "Invalid serial port path: '\(path)'."
        }
    }
}

// MARK: - Serial Transport Protocol

/// Abstraction over a physical POSIX serial port or a simulated serial device.
public protocol SerialTransport: AnyObject, Sendable {
    /// Whether the underlying serial connection is currently open.
    var isOpen: Bool { get }

    /// Invoked on a background queue whenever bytes are received from the port.
    var onReceive: (@Sendable (Data) -> Void)? { get set }

    /// Invoked when the port disconnects unexpectedly (e.g. USB unplug or EOF).
    /// The optional string provides a human-readable reason.
    var onDisconnect: (@Sendable (String?) -> Void)? { get set }

    /// Opens the serial port at `path` with the given configuration.
    func open(path: String, config: SerialConfig) throws

    /// Closes the serial port and releases all resources. Safe to call multiple times.
    func close()

    /// Writes `data` to the open serial port and returns the number of bytes written.
    @discardableResult
    func write(_ data: Data) throws -> Int

    /// Sets the DTR (Data Terminal Ready) modem control signal.
    func setDTR(_ enabled: Bool) throws

    /// Sets the RTS (Request To Send) modem control signal.
    func setRTS(_ enabled: Bool) throws

    /// Returns the current state of hardware modem control lines.
    func getModemLines() -> (dtr: Bool, rts: Bool, cts: Bool, dsr: Bool, dcd: Bool)
}

// MARK: - Factory

/// Convenience factory that picks the appropriate `SerialTransport` for a `SerialPortInfo`.
public enum SerialTransportFactory {
    public static func makeTransport(for port: SerialPortInfo) -> any SerialTransport {
        if port.isSimulated || port.path.hasPrefix("sim://") {
            return DemoSerialSimulator()
        }
        return POSIXSerialPort()
    }
}
