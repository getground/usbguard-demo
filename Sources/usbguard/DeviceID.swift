import Foundation
import IOKit

/// Identity of a physical USB device, read from the IORegistry.
struct USBDeviceInfo {
    let vendorID: Int
    let productID: Int
    let serial: String?
    let vendorName: String?
    let productName: String?
    /// True if a mounted-capable storage volume (IOMedia) hangs off this device.
    let isStorage: Bool

    /// Identifier used in the allowlist: "vvvv:pppp:SERIAL" (or "vvvv:pppp:*" if no serial).
    var id: String { DeviceID.make(vendorID: vendorID, productID: productID, serial: serial) }

    var hasSerial: Bool { serial != nil }

    var name: String {
        let n = [vendorName, productName].compactMap { $0 }.joined(separator: " ")
        return n.isEmpty ? "Unknown USB device" : n
    }

    /// Build from an IOUSBHostDevice / IOUSBDevice registry entry.
    init?(service: io_registry_entry_t) {
        guard let vid = IOReg.int(service, "idVendor"),
              let pid = IOReg.int(service, "idProduct") else { return nil }
        vendorID = vid
        productID = pid
        serial = IOReg.string(service, ["USB Serial Number", "kUSBSerialNumberString"])
        vendorName = IOReg.string(service, ["USB Vendor Name", "kUSBVendorString"])
        productName = IOReg.string(service, ["USB Product Name", "kUSBProductString"])
        isStorage = IOReg.hasDescendant(service, conformingTo: "IOMedia")
    }
}

enum DeviceID {
    static func make(vendorID: Int, productID: Int, serial: String?) -> String {
        String(format: "%04x:%04x:", vendorID, productID) + (serial ?? "*")
    }

    /// Validates and normalises a user-supplied ID. Returns nil if malformed.
    static func normalize(_ raw: String) -> String? {
        let parts = raw.trimmingCharacters(in: .whitespaces)
            .split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            .map(String.init)
        guard parts.count == 3 else { return nil }
        let hex = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        for p in parts[0...1] {
            guard p.count == 4, p.unicodeScalars.allSatisfy(hex.contains) else { return nil }
        }
        guard !parts[2].isEmpty else { return nil }
        return parts[0].lowercased() + ":" + parts[1].lowercased() + ":" + parts[2]
    }
}

/// Small helpers around the IOKit registry C API.
enum IOReg {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }

    static func int(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        (property(entry, key) as? NSNumber)?.intValue
    }

    static func string(_ entry: io_registry_entry_t, _ keys: [String]) -> String? {
        for key in keys {
            if let s = property(entry, key) as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    static func isUSBDevice(_ entry: io_registry_entry_t) -> Bool {
        IOObjectConformsTo(entry, "IOUSBHostDevice") != 0 || IOObjectConformsTo(entry, "IOUSBDevice") != 0
    }

    /// Walks up the IOService plane from `start` until it finds the USB device that owns it.
    /// Returns a retained object (caller must IOObjectRelease) or nil if not USB-attached.
    static func usbAncestor(of start: io_registry_entry_t) -> io_registry_entry_t? {
        var current = start
        IOObjectRetain(current)
        while true {
            if isUSBDevice(current) { return current }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            if kr != KERN_SUCCESS || parent == 0 { return nil }
            current = parent
        }
    }

    static func hasDescendant(_ entry: io_registry_entry_t, conformingTo cls: String) -> Bool {
        var iter: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(entry, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively),
                                            &iter) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iter) }
        var obj = IOIteratorNext(iter)
        while obj != 0 {
            let match = IOObjectConformsTo(obj, cls) != 0
            IOObjectRelease(obj)
            if match { return true }
            obj = IOIteratorNext(iter)
        }
        return false
    }
}
