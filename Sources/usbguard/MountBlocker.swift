import Foundation
import DiskArbitration
import IOKit

/// Uses DiskArbitration to veto mounts of USB-attached volumes whose device isn't allowlisted,
/// and unmounts any such volumes that were already mounted when the tool started.
final class MountBlocker {
    private let session: DASession

    private struct Classification {
        let isUSB: Bool
        let deviceID: String?
        let deviceName: String?
        let isMounted: Bool
    }

    init?() {
        guard let s = DASessionCreate(kCFAllocatorDefault) else { return nil }
        session = s
    }

    func start() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()

        DARegisterDiskAppearedCallback(session, nil, { disk, ctx in
            guard let ctx = ctx else { return }
            Unmanaged<MountBlocker>.fromOpaque(ctx).takeUnretainedValue().diskAppeared(disk)
        }, ctx)

        DARegisterDiskMountApprovalCallback(session, nil, { disk, ctx in
            guard let ctx = ctx else { return nil }
            return Unmanaged<MountBlocker>.fromOpaque(ctx).takeUnretainedValue().approveMount(disk)
        }, ctx)

        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }

    // MARK: - Callbacks

    /// Called before any volume mounts. Returning a dissenter refuses the mount.
    private func approveMount(_ disk: DADisk) -> Unmanaged<DADissenter>? {
        let c = classify(disk)
        guard c.isUSB else { return nil }
        let dev = "/dev/\(bsdName(disk))"

        if let id = c.deviceID, Allowlist.isAllowed(id) {
            Log.info("[ALLOWED] mount of \(dev)  \(id)  \(c.deviceName ?? "")")
            return nil
        }

        if let id = c.deviceID {
            Log.warn("[BLOCKED] mount of \(dev)  \(id)  \(c.deviceName ?? "")")
            Log.warn("  → to authorise: sudo \(CommandLine.arguments[0]) allow '\(id)'")
        } else {
            Log.warn("[BLOCKED] mount of \(dev)  (USB disk with unreadable identity — failing closed)")
        }

        let dissenter = DADissenterCreate(kCFAllocatorDefault,
                                          DAReturn(truncatingIfNeeded: kDAReturnNotPermitted),
                                          "Blocked by USBGuard: device is not on the allowlist" as CFString)
        // DiskArbitration takes ownership of the returned dissenter (+1).
        return Unmanaged.passRetained(dissenter)
    }

    /// Fires for every existing disk at startup and for new ones later.
    /// Used to kick off USB volumes that were mounted before we started.
    private func diskAppeared(_ disk: DADisk) {
        let c = classify(disk)
        guard c.isUSB, c.isMounted else { return }
        if let id = c.deviceID, Allowlist.isAllowed(id) { return }

        Log.warn("[UNMOUNTING] already-mounted /dev/\(bsdName(disk))  \(c.deviceID ?? "unknown id")  \(c.deviceName ?? "")")
        DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionDefault), { disk, dissenter, _ in
            guard let dissenter = dissenter else { return }
            var name = "?"
            if let p = DADiskGetBSDName(disk) { name = String(cString: p) }
            let reason = DADissenterGetStatusString(dissenter).map { $0 as String } ?? "unknown reason"
            Log.warn("[UNMOUNT FAILED] /dev/\(name) is STILL MOUNTED (\(reason)). Close open files and eject it manually.")
        }, nil)
    }

    // MARK: - Helpers

    private func classify(_ disk: DADisk) -> Classification {
        let desc = DADiskCopyDescription(disk) as? [String: Any] ?? [:]
        let proto = desc[kDADiskDescriptionDeviceProtocolKey as String] as? String
        let isMounted = desc[kDADiskDescriptionVolumePathKey as String] != nil

        var foundUSB = false
        var id: String?
        var name: String?

        // Walk up from the disk's IOMedia to the owning USB device. This also works for
        // synthesized APFS volumes, whose container sits on top of the USB physical store.
        let media = DADiskCopyIOMedia(disk)
        if media != 0 {
            if let usb = IOReg.usbAncestor(of: media) {
                foundUSB = true
                if let info = USBDeviceInfo(service: usb) {
                    id = info.id
                    name = info.name
                }
                IOObjectRelease(usb)
            }
            IOObjectRelease(media)
        }

        return Classification(isUSB: foundUSB || proto == "USB",
                              deviceID: id, deviceName: name, isMounted: isMounted)
    }

    private func bsdName(_ disk: DADisk) -> String {
        guard let p = DADiskGetBSDName(disk) else { return "?" }
        return String(cString: p)
    }
}
