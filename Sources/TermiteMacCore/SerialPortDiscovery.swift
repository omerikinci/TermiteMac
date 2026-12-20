import Foundation
import IOKit
import IOKit.serial
import os

// MARK: - Serial Port Discovery

/// Discovers macOS serial callout devices (`/dev/cu.*`) via IOKit and extracts USB metadata.
public enum SerialPortDiscovery {

    /// Enumerates all available serial ports on this Mac.
    ///
    /// USB / external serial adapters are sorted first, followed by other serial devices,
    /// followed by built-in Bluetooth and debug-console ports.
    /// - Parameter includeSimulator: When `true`, appends `SerialPortInfo.demoSimulator`.
    public static func discoverPorts(includeSimulator: Bool = false) -> [SerialPortInfo] {
        var discoveredByPath: [String: SerialPortInfo] = [:]

        // 1. Primary enumeration via IOKit IOSerialBSDClient
        for info in discoverViaIOKit() {
            discoveredByPath[info.path] = info
        }

        // 2. Fallback scan of /dev/cu.* for virtual or non-standard serial drivers
        for info in discoverFallbackDevCU(excluding: Set(discoveredByPath.keys)) {
            discoveredByPath[info.path] = info
        }

        var ports = Array(discoveredByPath.values).filter { port in
            // Exclude Apple's internal unopenable kernel debug console port
            port.name.lowercased() != "cu.debug-console"
        }
        ports.sort(by: portSortOrder)

        if includeSimulator {
            ports.append(SerialPortInfo.demoSimulator)
        }

        return ports
    }

    // MARK: - IOKit Enumeration

    private static func discoverViaIOKit() -> [SerialPortInfo] {
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue) as NSMutableDictionary? else {
            return []
        }
        matching[kIOSerialBSDTypeKey] = kIOSerialBSDAllTypes

        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard result == KERN_SUCCESS, iterator != 0 else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var ports: [SerialPortInfo] = []

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            guard let calloutPath = stringProperty(forKey: kIOCalloutDeviceKey, on: service),
                  !calloutPath.isEmpty else {
                continue
            }

            let name = URL(fileURLWithPath: calloutPath).lastPathComponent
            let metadata = extractMetadata(from: service)

            let displayName: String?
            if let product = metadata.productName, !product.isEmpty {
                displayName = "\(name) — \(product)"
            } else if let vendor = metadata.vendorName, !vendor.isEmpty {
                displayName = "\(name) — \(vendor)"
            } else {
                displayName = nil
            }

            let port = SerialPortInfo(
                path: calloutPath,
                name: name,
                displayName: displayName,
                vendorName: metadata.vendorName,
                productName: metadata.productName,
                serialNumber: metadata.serialNumber,
                vendorID: metadata.vendorID,
                productID: metadata.productID,
                isSimulated: false
            )
            ports.append(port)
        }

        return ports
    }

    private struct RegistryMetadata {
        var vendorName: String?
        var productName: String?
        var serialNumber: String?
        var vendorID: Int?
        var productID: Int?
    }

    /// Walks up the IORegistry `kIOServicePlane` parent chain to gather USB device properties.
    private static func extractMetadata(from service: io_registry_entry_t) -> RegistryMetadata {
        var metadata = RegistryMetadata()
        var current: io_registry_entry_t = service
        var ownsCurrent = false
        let maxDepth = 16

        for _ in 0..<maxDepth {
            if metadata.productName == nil {
                metadata.productName = firstNonEmptyString(
                    keys: ["USB Product Name", "kUSBProductString", "Product Name", "IOBluetoothDeviceName"],
                    on: current
                )
            }
            if metadata.vendorName == nil {
                metadata.vendorName = firstNonEmptyString(
                    keys: ["USB Vendor Name", "kUSBVendorString", "Vendor Name"],
                    on: current
                )
            }
            if metadata.serialNumber == nil {
                metadata.serialNumber = firstNonEmptyString(
                    keys: ["USB Serial Number", "kUSBSerialNumberString", "Serial Number"],
                    on: current
                )
            }
            if metadata.vendorID == nil {
                metadata.vendorID = intProperty(forKey: "idVendor", on: current)
            }
            if metadata.productID == nil {
                metadata.productID = intProperty(forKey: "idProduct", on: current)
            }

            // Stop early once we have all key USB metadata
            if metadata.productName != nil,
               metadata.vendorName != nil,
               metadata.serialNumber != nil,
               metadata.vendorID != nil,
               metadata.productID != nil {
                break
            }

            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            if ownsCurrent {
                IOObjectRelease(current)
            }
            guard kr == KERN_SUCCESS, parent != 0 else {
                ownsCurrent = false
                break
            }
            current = parent
            ownsCurrent = true
        }

        if ownsCurrent, current != 0 {
            IOObjectRelease(current)
        }

        return metadata
    }

    private static func firstNonEmptyString(keys: [String], on entry: io_registry_entry_t) -> String? {
        for key in keys {
            if let value = stringProperty(forKey: key, on: entry)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func stringProperty(forKey key: String, on entry: io_registry_entry_t) -> String? {
        guard let unmanaged = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        let value = unmanaged.takeRetainedValue()
        return value as? String
    }

    private static func intProperty(forKey key: String, on entry: io_registry_entry_t) -> Int? {
        guard let unmanaged = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        let value = unmanaged.takeRetainedValue()
        if let number = value as? NSNumber {
            return number.intValue
        }
        return nil
    }

    // MARK: - Fallback /dev/cu.* Scan

    private static func discoverFallbackDevCU(excluding existingPaths: Set<String>) -> [SerialPortInfo] {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/dev") else {
            return []
        }

        var results: [SerialPortInfo] = []
        for entry in entries where entry.hasPrefix("cu.") {
            let fullPath = "/dev/\(entry)"
            guard !existingPaths.contains(fullPath) else { continue }
            results.append(SerialPortInfo(path: fullPath, name: entry))
        }
        return results
    }

    // MARK: - Sorting

    private static func portSortOrder(_ lhs: SerialPortInfo, _ rhs: SerialPortInfo) -> Bool {
        let lhsRank = sortRank(for: lhs)
        let rhsRank = sortRank(for: rhs)
        if lhsRank != rhsRank {
            return lhsRank < rhsRank
        }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    /// Lower rank appears earlier in the port list:
    /// 0 = USB / external UART adapters
    /// 1 = Other serial devices
    /// 2 = Built-in Bluetooth / debug consoles
    private static func sortRank(for port: SerialPortInfo) -> Int {
        let lower = port.name.lowercased()

        let builtInMarkers = [
            "bluetooth",
            "blth",
            "debug-console",
            "wlan-debug",
            "iphone-wireless",
            "beats",
            "airpods"
        ]
        if builtInMarkers.contains(where: { lower.contains($0) }) {
            return 2
        }

        if port.vendorID != nil || port.productID != nil {
            return 0
        }

        let usbMarkers = [
            "usbserial",
            "usbmodem",
            "slab_usbtouart",
            "wchusbserial",
            "ftdi",
            "pl2303",
            "cp210",
            "ch34",
            "jlink",
            "stlink",
            "serial"
        ]
        if usbMarkers.contains(where: { lower.contains($0) }) {
            return 0
        }

        return 1
    }
}

// MARK: - Live USB / Serial Hot-Plug Monitor

/// Watches IOKit for serial device attach (`kIOFirstMatchNotification`) and detach
/// (`kIOTerminatedNotification`) events on a background queue.
public final class SerialPortMonitor: @unchecked Sendable {
    private let includeSimulator: Bool
    private let onPortsChanged: @Sendable ([SerialPortInfo]) -> Void
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let queueKeyValue: UInt8 = 1

    private let stateLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    // Accessed strictly on `queue`
    private var notificationPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var debounceWorkItem: DispatchWorkItem?

    /// Whether the monitor is currently listening for hot-plug notifications.
    public var isMonitoring: Bool {
        stateLock.withLock { $0 }
    }

    /// Creates a new serial port hot-plug monitor.
    /// - Parameters:
    ///   - includeSimulator: Whether to include `SerialPortInfo.demoSimulator` in emitted port lists.
    ///   - onPortsChanged: Callback invoked whenever ports are added or removed (on a background queue).
    public init(
        includeSimulator: Bool = false,
        onPortsChanged: @escaping @Sendable ([SerialPortInfo]) -> Void
    ) {
        self.includeSimulator = includeSimulator
        self.onPortsChanged = onPortsChanged
        self.queue = DispatchQueue(label: "com.termitemac.serial.discovery", qos: .utility)
        self.queue.setSpecific(key: queueKey, value: queueKeyValue)
    }

    deinit {
        stop()
    }

    /// Starts observing IOKit serial port attach/detach notifications.
    /// - Parameter emitInitial: When `true`, immediately dispatches the current port list.
    public func start(emitInitial: Bool = true) {
        let shouldStart = stateLock.withLock { active -> Bool in
            if active { return false }
            active = true
            return true
        }
        guard shouldStart else { return }

        queue.async { [weak self] in
            guard let self else { return }
            self.setupIOKitNotifications()
            if emitInitial {
                let ports = SerialPortDiscovery.discoverPorts(includeSimulator: self.includeSimulator)
                self.onPortsChanged(ports)
            }
        }
    }

    /// Stops observing IOKit notifications and releases the notification port and iterators.
    public func stop() {
        let wasActive = stateLock.withLock { active -> Bool in
            if !active { return false }
            active = false
            return true
        }
        guard wasActive else { return }

        if DispatchQueue.getSpecific(key: queueKey) == queueKeyValue {
            teardownIOKitNotifications()
        } else {
            queue.sync {
                self.teardownIOKitNotifications()
            }
        }
    }

    /// Forces an immediate re-scan and invokes `onPortsChanged`.
    public func refreshNow() {
        queue.async { [weak self] in
            guard let self else { return }
            let ports = SerialPortDiscovery.discoverPorts(includeSimulator: self.includeSimulator)
            self.onPortsChanged(ports)
        }
    }

    // MARK: - Private IOKit Lifecycle (called on `queue`)

    private func setupIOKitNotifications() {
        guard isMonitoring else { return }
        guard let notifyPort = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notificationPort = notifyPort
        IONotificationPortSetDispatchQueue(notifyPort, queue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let callback: IOServiceMatchingCallback = { refcon, iterator in
            SerialPortMonitor.drainIterator(iterator)
            guard let refcon else { return }
            let monitor = Unmanaged<SerialPortMonitor>.fromOpaque(refcon).takeUnretainedValue()
            monitor.scheduleDebouncedRefresh()
        }

        if let matchDict = Self.makeSerialMatchingDictionary() {
            var iter: io_iterator_t = 0
            let kr = IOServiceAddMatchingNotification(
                notifyPort,
                kIOFirstMatchNotification,
                matchDict,
                callback,
                refcon,
                &iter
            )
            if kr == KERN_SUCCESS {
                addedIterator = iter
                // Drain existing entries to arm the notification
                Self.drainIterator(iter)
            }
        }

        if let termDict = Self.makeSerialMatchingDictionary() {
            var iter: io_iterator_t = 0
            let kr = IOServiceAddMatchingNotification(
                notifyPort,
                kIOTerminatedNotification,
                termDict,
                callback,
                refcon,
                &iter
            )
            if kr == KERN_SUCCESS {
                removedIterator = iter
                // Drain existing entries to arm the notification
                Self.drainIterator(iter)
            }
        }
    }

    private func teardownIOKitNotifications() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil

        if addedIterator != 0 {
            IOObjectRelease(addedIterator)
            addedIterator = 0
        }
        if removedIterator != 0 {
            IOObjectRelease(removedIterator)
            removedIterator = 0
        }
        if let notifyPort = notificationPort {
            IONotificationPortSetDispatchQueue(notifyPort, nil)
            IONotificationPortDestroy(notifyPort)
            notificationPort = nil
        }
    }

    private func scheduleDebouncedRefresh() {
        guard isMonitoring else { return }
        debounceWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isMonitoring else { return }
            let ports = SerialPortDiscovery.discoverPorts(includeSimulator: self.includeSimulator)
            self.onPortsChanged(ports)
        }
        debounceWorkItem = workItem
        // Brief coalesce window for composite USB adapters (e.g. dual-port FTDI / ST-Link)
        queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: workItem)
    }

    private static func makeSerialMatchingDictionary() -> CFMutableDictionary? {
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue) as NSMutableDictionary? else {
            return nil
        }
        matching[kIOSerialBSDTypeKey] = kIOSerialBSDAllTypes
        return matching
    }

    private static func drainIterator(_ iterator: io_iterator_t) {
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            IOObjectRelease(service)
        }
    }
}
