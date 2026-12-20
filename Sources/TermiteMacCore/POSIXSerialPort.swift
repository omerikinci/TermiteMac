import Darwin
import Foundation
import os

// MARK: - macOS Custom Baud Rate ioctl

/// Matches `<IOKit/serial/ioss.h>`: `#define IOSSIOSPEED _IOW('T', 2, speed_t)`.
/// Evaluates to `0x80085402` on 64-bit macOS (`sizeof(speed_t) == 8`) and `0x80045402` on 32-bit.
private let IOSSIOSPEED: UInt =
    0x8000_0000
    | (UInt(MemoryLayout<speed_t>.size & 0x1FFF) << 16)
    | (UInt(UnicodeScalar("T").value) << 8)
    | 2

// MARK: - POSIX Serial Port Implementation

/// Non-blocking POSIX serial transport supporting real `/dev/cu.*` devices and PTYs (`/dev/ttys*`).
public final class POSIXSerialPort: SerialTransport, @unchecked Sendable {

    private struct State {
        var fd: Int32 = -1
        var path: String?
        var isPTY: Bool = false
        var isClosing: Bool = false
        var originalTermios: termios?
        var readSource: (any DispatchSourceRead)?
        var closeSemaphore: DispatchSemaphore?
        var cachedDTR: Bool = false
        var cachedRTS: Bool = false
        var onReceive: (@Sendable (Data) -> Void)?
        var onDisconnect: (@Sendable (String?) -> Void)?
    }

    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())
    private let readQueue: DispatchQueue
    private let readQueueKey = DispatchSpecificKey<UInt8>()
    private let readQueueKeyValue: UInt8 = 1

    private static let readChunkSize = 16 * 1024
    private static let writeTimeoutSeconds: TimeInterval = 2.0

    public init() {
        self.readQueue = DispatchQueue(label: "com.termitemac.serial.posix.read", qos: .userInteractive)
        self.readQueue.setSpecific(key: readQueueKey, value: readQueueKeyValue)
    }

    deinit {
        close()
    }

    // MARK: - SerialTransport Properties

    public var isOpen: Bool {
        stateLock.withLock { $0.fd >= 0 && !$0.isClosing }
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
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            throw SerialPortError.invalidPath(path)
        }

        let alreadyOpen = stateLock.withLock { $0.fd >= 0 }
        if alreadyOpen {
            throw SerialPortError.alreadyOpen
        }

        let fd = Darwin.open(trimmedPath, O_RDWR | O_NOCTTY | O_NONBLOCK)
        if fd < 0 {
            let code = errno
            throw SerialPortError.openFailed(
                path: trimmedPath,
                errno: code,
                message: Self.errnoMessage(code)
            )
        }

        let isPTY = trimmedPath.hasPrefix("/dev/ttys")
            || trimmedPath.hasPrefix("/dev/pty")
            || trimmedPath.hasPrefix("/dev/pts/")

        do {
            // Request exclusive access on real serial ports (PTYs may return ENOTTY)
            if ioctl(fd, UInt(TIOCEXCL)) != 0 {
                let code = errno
                if !isPTY && code != ENOTTY && code != EOPNOTSUPP && code != EINVAL {
                    throw SerialPortError.configurationFailed(
                        "Failed to set exclusive access (TIOCEXCL): \(Self.errnoMessage(code))"
                    )
                }
            }

            // Save original termios so it can be restored on close
            var origTermios = termios()
            guard tcgetattr(fd, &origTermios) == 0 else {
                let code = errno
                throw SerialPortError.configurationFailed(
                    "tcgetattr failed: \(Self.errnoMessage(code))"
                )
            }

            try configureTermios(fd: fd, base: origTermios, config: config, isPTY: isPTY)

            // Discard any stale buffered bytes before starting reads
            _ = tcflush(fd, TCIOFLUSH)

            // Apply initial DTR/RTS states (tolerate ENOTTY on PTYs)
            try? applyModemBit(fd: fd, bit: TIOCM_DTR, enabled: config.dtrOnConnect, isPTY: isPTY)
            try? applyModemBit(fd: fd, bit: TIOCM_RTS, enabled: config.rtsOnConnect, isPTY: isPTY)

            let closeSemaphore = DispatchSemaphore(value: 0)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: readQueue)

            source.setEventHandler { [weak self] in
                self?.handleReadableEvent(fd: fd)
            }

            let savedTermios = origTermios
            source.setCancelHandler {
                var restore = savedTermios
                _ = tcsetattr(fd, TCSANOW, &restore)
                _ = Darwin.close(fd)
                closeSemaphore.signal()
            }

            let stored = stateLock.withLock { state -> Bool in
                if state.fd >= 0 {
                    return false
                }
                state.fd = fd
                state.path = trimmedPath
                state.isPTY = isPTY
                state.isClosing = false
                state.originalTermios = savedTermios
                state.readSource = source
                state.closeSemaphore = closeSemaphore
                state.cachedDTR = config.dtrOnConnect
                state.cachedRTS = config.rtsOnConnect
                return true
            }

            guard stored else {
                source.setEventHandler {}
                source.setCancelHandler {}
                source.cancel()
                source.resume()
                throw SerialPortError.alreadyOpen
            }

            source.resume()
        } catch {
            _ = Darwin.close(fd)
            throw error
        }
    }

    public func close() {
        closeInternal(disconnectReason: nil)
    }

    // MARK: - Write

    @discardableResult
    public func write(_ data: Data) throws -> Int {
        let fd = stateLock.withLock { state -> Int32 in
            state.isClosing ? -1 : state.fd
        }
        guard fd >= 0 else {
            throw SerialPortError.notOpen
        }
        guard !data.isEmpty else {
            return 0
        }

        let totalBytes = data.count
        var bytesWritten = 0
        let deadline = Date().addingTimeInterval(Self.writeTimeoutSeconds)

        try data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }

            while bytesWritten < totalBytes {
                guard isOpen else {
                    throw SerialPortError.notOpen
                }

                let remaining = totalBytes - bytesWritten
                let result = Darwin.write(fd, basePtr.advanced(by: bytesWritten), remaining)

                if result > 0 {
                    bytesWritten += result
                    continue
                }

                if result == 0 {
                    let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
                    if remainingMs <= 0 {
                        throw SerialPortError.writeFailed(
                            EAGAIN,
                            "Write timed out after \(bytesWritten)/\(totalBytes) bytes."
                        )
                    }
                    usleep(1000)
                    continue
                }

                let code = errno
                if code == EINTR {
                    continue
                }

                if code == EAGAIN || code == EWOULDBLOCK {
                    let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
                    if remainingMs <= 0 {
                        throw SerialPortError.writeFailed(
                            code,
                            "Write timed out after \(bytesWritten)/\(totalBytes) bytes."
                        )
                    }

                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollResult = Darwin.poll(&pfd, 1, min(remainingMs, 50))
                    if pollResult < 0 {
                        let pollErr = errno
                        if pollErr == EINTR { continue }
                        throw SerialPortError.writeFailed(pollErr, Self.errnoMessage(pollErr))
                    }
                    if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                        let msg = "Serial device disconnected during write."
                        closeInternal(disconnectReason: msg)
                        throw SerialPortError.writeFailed(EIO, msg)
                    }
                    continue
                }

                let message = Self.errnoMessage(code)
                if code == ENXIO || code == EIO || code == EBADF || code == EPIPE || code == ENODEV {
                    closeInternal(disconnectReason: "Serial device disconnected: \(message)")
                }
                throw SerialPortError.writeFailed(code, message)
            }
        }

        return bytesWritten
    }

    // MARK: - Modem Control Lines

    public func setDTR(_ enabled: Bool) throws {
        let (fd, isPTY) = stateLock.withLock { state -> (Int32, Bool) in
            (state.isClosing ? -1 : state.fd, state.isPTY)
        }
        guard fd >= 0 else {
            throw SerialPortError.notOpen
        }
        try applyModemBit(fd: fd, bit: TIOCM_DTR, enabled: enabled, isPTY: isPTY)
        stateLock.withLock { $0.cachedDTR = enabled }
    }

    public func setRTS(_ enabled: Bool) throws {
        let (fd, isPTY) = stateLock.withLock { state -> (Int32, Bool) in
            (state.isClosing ? -1 : state.fd, state.isPTY)
        }
        guard fd >= 0 else {
            throw SerialPortError.notOpen
        }
        try applyModemBit(fd: fd, bit: TIOCM_RTS, enabled: enabled, isPTY: isPTY)
        stateLock.withLock { $0.cachedRTS = enabled }
    }

    public func getModemLines() -> (dtr: Bool, rts: Bool, cts: Bool, dsr: Bool, dcd: Bool) {
        let snapshot = stateLock.withLock { state -> (fd: Int32, dtr: Bool, rts: Bool) in
            (state.isClosing ? -1 : state.fd, state.cachedDTR, state.cachedRTS)
        }
        guard snapshot.fd >= 0 else {
            return (false, false, false, false, false)
        }

        var status: Int32 = 0
        if ioctl(snapshot.fd, UInt(TIOCMGET), &status) == 0 {
            return (
                dtr: (status & TIOCM_DTR) != 0,
                rts: (status & TIOCM_RTS) != 0,
                cts: (status & TIOCM_CTS) != 0,
                dsr: (status & TIOCM_DSR) != 0,
                dcd: (status & TIOCM_CD) != 0
            )
        }

        return (snapshot.dtr, snapshot.rts, false, false, false)
    }

    // MARK: - Private Termios & Modem Configuration

    private func configureTermios(
        fd: Int32,
        base: termios,
        config: SerialConfig,
        isPTY: Bool
    ) throws {
        var options = base

        // Raw non-canonical mode (disables echo, line editing, CR/LF translation, signals)
        cfmakeraw(&options)

        // Enable receiver and ignore modem status lines for open/read
        options.c_cflag |= tcflag_t(CLOCAL | CREAD)

        // Data bits
        options.c_cflag &= ~tcflag_t(CSIZE)
        switch config.dataBits {
        case .five:
            options.c_cflag |= tcflag_t(CS5)
        case .six:
            options.c_cflag |= tcflag_t(CS6)
        case .seven:
            options.c_cflag |= tcflag_t(CS7)
        case .eight:
            options.c_cflag |= tcflag_t(CS8)
        }

        // Parity
        switch config.parity {
        case .none:
            options.c_cflag &= ~tcflag_t(PARENB | PARODD)
            options.c_iflag &= ~tcflag_t(INPCK | ISTRIP)
        case .odd:
            options.c_cflag |= tcflag_t(PARENB | PARODD)
            options.c_iflag |= tcflag_t(INPCK)
        case .even:
            options.c_cflag |= tcflag_t(PARENB)
            options.c_cflag &= ~tcflag_t(PARODD)
            options.c_iflag |= tcflag_t(INPCK)
        }

        // Stop bits
        switch config.stopBits {
        case .one:
            options.c_cflag &= ~tcflag_t(CSTOPB)
        case .two:
            options.c_cflag |= tcflag_t(CSTOPB)
        }

        // Flow control
        let hwFlowMask = tcflag_t(CCTS_OFLOW | CRTS_IFLOW)
        switch config.flowControl {
        case .none:
            options.c_cflag &= ~hwFlowMask
            options.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        case .rtsCts:
            options.c_cflag |= hwFlowMask
            options.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        case .xonXoff:
            options.c_cflag &= ~hwFlowMask
            options.c_iflag |= tcflag_t(IXON | IXOFF)
        }

        // Non-blocking read behavior
        withUnsafeMutableBytes(of: &options.c_cc) { raw in
            raw[Int(VMIN)] = 0
            raw[Int(VTIME)] = 0
        }

        guard config.baudRate > 0 else {
            throw SerialPortError.configurationFailed("Invalid baud rate: \(config.baudRate).")
        }

        // Apply standard baud rate via cfsetspeed if supported; otherwise set a baseline
        // speed before tcsetattr and follow up with macOS IOSSIOSPEED.
        let standardSpeed = Self.standardPOSIXSpeed(for: config.baudRate)
        if let speed = standardSpeed {
            _ = cfsetspeed(&options, speed)
        } else {
            _ = cfsetspeed(&options, speed_t(B115200))
        }

        guard tcsetattr(fd, TCSANOW, &options) == 0 else {
            let code = errno
            throw SerialPortError.configurationFailed(
                "tcsetattr failed: \(Self.errnoMessage(code))"
            )
        }

        // Always invoke IOSSIOSPEED for custom baud rates (74880, 250000, 921600, 2000000, etc.),
        // and as confirmation for any rate. PTY devices do not implement IOSSIOSPEED and return
        // ENOTTY/EINVAL, which we handle gracefully.
        var customSpeed = speed_t(config.baudRate)
        if ioctl(fd, IOSSIOSPEED, &customSpeed) != 0 {
            let code = errno
            let isUnsupportedOnDevice = (code == ENOTTY || code == EINVAL || code == EOPNOTSUPP)
            if isPTY && isUnsupportedOnDevice {
                // Expected on PTY devices (e.g. automated loopback tests)
                return
            }
            if standardSpeed == nil {
                // For real serial ports requesting a non-standard baud rate, fail unless it's a PTY
                if isatty(fd) == 1 && code == ENOTTY {
                    return
                }
                throw SerialPortError.configurationFailed(
                    "Failed to set custom baud rate \(config.baudRate) via IOSSIOSPEED: \(Self.errnoMessage(code))"
                )
            }
        }
    }

    private func applyModemBit(fd: Int32, bit: Int32, enabled: Bool, isPTY: Bool) throws {
        var status: Int32 = 0
        if ioctl(fd, UInt(TIOCMGET), &status) != 0 {
            let code = errno
            if isPTY || code == ENOTTY || code == EINVAL || code == EOPNOTSUPP {
                return
            }
            throw SerialPortError.configurationFailed(
                "TIOCMGET failed: \(Self.errnoMessage(code))"
            )
        }

        if enabled {
            status |= bit
        } else {
            status &= ~bit
        }

        if ioctl(fd, UInt(TIOCMSET), &status) != 0 {
            let code = errno
            if isPTY || code == ENOTTY || code == EINVAL || code == EOPNOTSUPP {
                return
            }
            throw SerialPortError.configurationFailed(
                "TIOCMSET failed: \(Self.errnoMessage(code))"
            )
        }
    }

    // MARK: - Private Read & Disconnect Handling (called on `readQueue`)

    private func handleReadableEvent(fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: Self.readChunkSize)

        // Drain up to 4 chunks per dispatch event so high-throughput streams stay responsive
        // without starving cancellation.
        for _ in 0..<4 {
            let currentlyOpen = stateLock.withLock { $0.fd == fd && !$0.isClosing }
            guard currentlyOpen else { return }

            let bytesRead = Darwin.read(fd, &buffer, Self.readChunkSize)
            if bytesRead > 0 {
                let chunk = Data(buffer.prefix(bytesRead))
                let callback = stateLock.withLock { $0.onReceive }
                callback?(chunk)
                if bytesRead < Self.readChunkSize {
                    break
                }
                continue
            }

            if bytesRead == 0 {
                closeInternal(disconnectReason: "Serial port closed by remote end (EOF).")
                return
            }

            let code = errno
            if code == EAGAIN || code == EWOULDBLOCK || code == EINTR {
                break
            }

            let message = Self.errnoMessage(code)
            if code == ENXIO || code == EIO || code == EBADF || code == ENODEV {
                closeInternal(disconnectReason: "Serial device disconnected: \(message)")
            } else {
                closeInternal(disconnectReason: "Serial read error (\(code)): \(message)")
            }
            return
        }
    }

    private func closeInternal(disconnectReason: String?) {
        let teardown = stateLock.withLock { state -> (
            source: (any DispatchSourceRead)?,
            semaphore: DispatchSemaphore?,
            onDisconnect: (@Sendable (String?) -> Void)?
        )? in
            guard state.fd >= 0 && !state.isClosing else {
                return nil
            }
            state.isClosing = true
            state.fd = -1
            state.path = nil
            state.originalTermios = nil
            let source = state.readSource
            let semaphore = state.closeSemaphore
            state.readSource = nil
            state.closeSemaphore = nil
            return (source, semaphore, disconnectReason != nil ? state.onDisconnect : nil)
        }

        guard let teardown else { return }

        teardown.source?.cancel()

        // If called from outside readQueue, wait briefly for the cancel handler to close the fd
        // so an immediate close() -> open() on the same path never races on TIOCEXCL.
        if DispatchQueue.getSpecific(key: readQueueKey) != readQueueKeyValue {
            _ = teardown.semaphore?.wait(timeout: .now() + .seconds(1))
        }

        if let reason = disconnectReason {
            teardown.onDisconnect?(reason)
        }
    }

    // MARK: - Helpers

    private static func standardPOSIXSpeed(for baudRate: Int) -> speed_t? {
        switch baudRate {
        case 50: return speed_t(B50)
        case 75: return speed_t(B75)
        case 110: return speed_t(B110)
        case 134: return speed_t(B134)
        case 150: return speed_t(B150)
        case 200: return speed_t(B200)
        case 300: return speed_t(B300)
        case 600: return speed_t(B600)
        case 1200: return speed_t(B1200)
        case 1800: return speed_t(B1800)
        case 2400: return speed_t(B2400)
        case 4800: return speed_t(B4800)
        case 9600: return speed_t(B9600)
        case 19200: return speed_t(B19200)
        case 38400: return speed_t(B38400)
        case 57600: return speed_t(B57600)
        case 115200: return speed_t(B115200)
        case 230400: return speed_t(B230400)
        default: return nil
        }
    }

    private static func errnoMessage(_ code: Int32) -> String {
        if let cString = strerror(code) {
            return String(cString: cString)
        }
        return "Unknown error"
    }
}
