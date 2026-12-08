import Foundation
import IOKit

/// Watches every USB device (any class: storage, keyboard, hub, NIC...) being attached/detached
/// and logs its identifier. This part only *observes*; blocking is done by MountBlocker.
final class USBMonitor {
    private enum Event { case present, connected, disconnected, silent }

    private var port: IONotificationPortRef?
    private var addedIter: io_iterator_t = 0
    private var removedIter: io_iterator_t = 0

    func start() -> Bool {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return false }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(),
                           IONotificationPortGetRunLoopSource(port).takeUnretainedValue(),
                           .defaultMode)

        let ctx = Unmanaged.passUnretained(self).toOpaque()

        // Each call consumes one reference to the matching dictionary, so create a fresh one each time.
        var kr = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
                                                  IOServiceMatching("IOUSBHostDevice"),
                                                  { ctx, iter in
            guard let ctx = ctx else { return }
            Unmanaged<USBMonitor>.fromOpaque(ctx).takeUnretainedValue().drain(iter, as: .connected)
        }, ctx, &addedIter)
        guard kr == KERN_SUCCESS else { return false }

        kr = IOServiceAddMatchingNotification(port, kIOTerminatedNotification,
                                              IOServiceMatching("IOUSBHostDevice"),
                                              { ctx, iter in
            guard let ctx = ctx else { return }
            Unmanaged<USBMonitor>.fromOpaque(ctx).takeUnretainedValue().drain(iter, as: .disconnected)
        }, ctx, &removedIter)
        guard kr == KERN_SUCCESS else { return false }

        // Draining the iterators arms the notifications; the first batch is what's already attached.
        drain(addedIter, as: .present)
        drain(removedIter, as: .silent)
        return true
    }

    private func drain(_ iter: io_iterator_t, as event: Event) {
        var service = IOIteratorNext(iter)
        while service != 0 {
            if event != .silent, let info = USBDeviceInfo(service: service) {
                log(info, event)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
    }

    private func log(_ info: USBDeviceInfo, _ event: Event) {
        switch event {
        case .disconnected:
            Log.info("[DISCONNECTED] \(info.id)  \(info.name)")
        case .present, .connected:
            let tag = event == .present ? "[PRESENT]" : "[CONNECTED]"
            let status = Allowlist.isAllowed(info.id)
                ? "allowlisted"
                : "not allowlisted (storage from this device will be blocked)"
            Log.info("\(tag) \(info.id)  \(info.name)  — \(status)")
            if !info.hasSerial {
                Log.warn("  ⚠ device reports no serial number; allowlisting it allows every unit of this model")
            }
        case .silent:
            break
        }
    }

    /// Snapshot of currently attached USB devices.
    static func connectedDevices() -> [USBDeviceInfo] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"),
                                           &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var result: [USBDeviceInfo] = []
        var service = IOIteratorNext(iter)
        while service != 0 {
            if let info = USBDeviceInfo(service: service) { result.append(info) }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
        return result
    }
}
