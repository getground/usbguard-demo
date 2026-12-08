import Foundation

let usageText = """
usbguard — demo USB storage blocker for macOS

USAGE:
  sudo usbguard run                         Watch USB devices and block non-allowlisted storage
  usbguard list                             Show connected USB devices and their status
  usbguard allowlist                        Show the allowlist
  sudo usbguard allow <id> [--name "..."]   Authorise a device (id = vvvv:pppp:SERIAL or vvvv:pppp:*)
  sudo usbguard deny <id>                   Remove a device from the allowlist

Allowlist file: \(Allowlist.file.path)
Tip: quote IDs containing '*' so the shell doesn't expand them, e.g. '0781:5583:*'
"""

func fail(_ message: String, code: Int32 = 1) -> Never {
    Log.error(message)
    exit(code)
}

func requireRoot(_ what: String) {
    if geteuid() != 0 { fail("'\(what)' must be run as root (use sudo)") }
}

func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s + " " : s + String(repeating: " ", count: width - s.count)
}

// MARK: - Commands

func cmdRun() -> Never {
    requireRoot("run")
    setvbuf(stdout, nil, _IOLBF, 0) // line-buffered so launchd log files update live

    let monitor = USBMonitor()
    guard monitor.start() else { fail("could not register IOKit USB notifications") }
    guard let blocker = MountBlocker() else { fail("could not create DiskArbitration session") }
    blocker.start()

    Log.info("USBGuard running — allowlist: \(Allowlist.file.path) (\(Allowlist.load().count) entries). Ctrl-C to stop.")
    withExtendedLifetime((monitor, blocker)) {
        CFRunLoopRun()
    }
    exit(0)
}

func cmdList() {
    let devices = USBMonitor.connectedDevices()
    if devices.isEmpty { print("No USB devices found."); return }
    print(pad("STATUS", 12) + pad("TYPE", 10) + pad("ID", 36) + "NAME")
    for d in devices {
        let allowed = Allowlist.isAllowed(d.id)
        let status: String
        if d.isStorage { status = allowed ? "ALLOWED" : "BLOCKED" }
        else { status = allowed ? "allowed" : "monitored" }
        print(pad(status, 12) + pad(d.isStorage ? "storage" : "other", 10) + pad(d.id, 36) + d.name)
    }
    print("\nSTATUS shows the policy. It is only enforced while 'usbguard run' is active.")
    print("Only storage is blocked; other device types are logged but not blocked.")
}

func cmdAllowlist() {
    let entries = Allowlist.load()
    if entries.isEmpty { print("Allowlist is empty (\(Allowlist.file.path))."); return }
    let df = DateFormatter()
    df.dateStyle = .medium
    df.timeStyle = .short
    print(pad("ID", 36) + pad("ADDED", 24) + "NAME")
    for e in entries { print(pad(e.id, 36) + pad(df.string(from: e.addedAt), 24) + e.name) }
}

func cmdAllow(_ args: [String]) {
    requireRoot("allow")
    guard let raw = args.first, let id = DeviceID.normalize(raw) else {
        fail("expected an id like 0781:5583:4C530001234567 (see 'usbguard list')", code: 64)
    }
    var name: String?
    if let i = args.firstIndex(of: "--name"), i + 1 < args.count { name = args[i + 1] }
    if name == nil {
        name = USBMonitor.connectedDevices().first { Allowlist.matches(entryID: id, deviceID: $0.id) }?.name
    }

    var entries = Allowlist.load()
    if entries.contains(where: { $0.id.lowercased() == id.lowercased() }) {
        print("\(id) is already on the allowlist.")
        return
    }
    entries.append(AllowEntry(id: id, name: name ?? "Unnamed device", addedAt: Date()))
    do { try Allowlist.save(entries) } catch { fail("could not write allowlist: \(error)") }

    print("Allowed \(id) (\(name ?? "Unnamed device")).")
    if id.hasSuffix(":*") {
        print("⚠ Wildcard entry: ANY device with this vendor/product ID is now allowed.")
    }
    print("Unplug and replug the device to mount it (or use: diskutil mountDisk <diskN>).")
}

func cmdDeny(_ args: [String]) {
    requireRoot("deny")
    guard let raw = args.first, let id = DeviceID.normalize(raw) else {
        fail("expected an id like 0781:5583:4C530001234567", code: 64)
    }
    var entries = Allowlist.load()
    let before = entries.count
    entries.removeAll { $0.id.lowercased() == id.lowercased() }
    if entries.count == before { print("\(id) was not on the allowlist."); return }
    do { try Allowlist.save(entries) } catch { fail("could not write allowlist: \(error)") }
    print("Removed \(id). It will be blocked the next time it is mounted.")
    print("(Volumes from it that are mounted right now stay mounted until ejected or 'usbguard run' restarts.)")
}

// MARK: - Entry point

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "run": cmdRun()
case "list": cmdList()
case "allowlist": cmdAllowlist()
case "allow": cmdAllow(Array(args.dropFirst()))
case "deny": cmdDeny(Array(args.dropFirst()))
case "-h", "--help", "help": print(usageText)
default:
    print(usageText)
    exit(64)
}
