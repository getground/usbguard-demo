# usbguard: USB storage blocker demo for macOS

This is a small command-line tool. It blocks USB storage from mounting unless the device is on an allowlist, logs the identifier of every USB device that connects, and lets you authorise devices from the command line. It only uses Apple system frameworks (IOKit and DiskArbitration), so it doesn't need any Apple entitlements or extra packages.

## How it works

| Part | Framework | What it does |
|---|---|---|
| `USBMonitor` | IOKit | Watches every USB device (any type) connecting and disconnecting, and logs its ID |
| `MountBlocker` | DiskArbitration | Refuses mounts from USB disks that aren't allowlisted. When it starts, it unmounts any such volumes that are already mounted |
| `Allowlist` | JSON | Reads `/Library/Application Support/USBGuard/allowlist.json` (root-owned, readable by everyone). The file is re-read for each decision, so changes apply immediately |

**Device ID format:** `vendorID:productID:serial`, for example `0781:5583:4C530001234567`.
Some devices don't report a serial number. For those, the ID is `0781:5583:*`, and that entry matches **every** unit of that model.

## Build

You need the Xcode Command Line Tools (`xcode-select --install`). Requires macOS 12 or later.

```bash
swift build -c release
# the binary is at .build/release/usbguard
```

## Try it

```bash
# Terminal 1: start the blocker
sudo .build/release/usbguard run

# Plug in a USB stick. You should see:
#   [CONNECTED] 0781:5583:4C530001234567  SanDisk Ultra — not allowlisted ...
#   [BLOCKED] mount of /dev/disk4s1  0781:5583:4C530001234567  SanDisk Ultra
#     → to authorise: sudo usbguard allow '0781:5583:4C530001234567'
# The drive does not appear in Finder. `diskutil list` still shows the disk.

# Terminal 2
.build/release/usbguard list                          # shows the drive as BLOCKED
sudo .build/release/usbguard allow '0781:5583:4C530001234567' --name "My work drive"
.build/release/usbguard allowlist

# Replug the drive (or: diskutil mountDisk disk4) → [ALLOWED], and it mounts

sudo .build/release/usbguard deny '0781:5583:4C530001234567'   # replug → blocked again
```

You can also see the events in Console.app, or with:
`log stream --predicate 'subsystem == "com.local.usbguard"'`

## Install as a background service (optional)

```bash
sudo cp .build/release/usbguard /usr/local/bin/usbguard
sudo cp packaging/com.local.usbguard.plist /Library/LaunchDaemons/
sudo launchctl bootstrap system /Library/LaunchDaemons/com.local.usbguard.plist
tail -f /var/log/usbguard.log
```

To uninstall:

```bash
sudo launchctl bootout system/com.local.usbguard
sudo rm /Library/LaunchDaemons/com.local.usbguard.plist /usr/local/bin/usbguard
sudo rm -rf "/Library/Application Support/USBGuard"
```

If something goes wrong, stopping the process (Ctrl-C, or `launchctl bootout`) restores normal behaviour straight away.

## Limitations (please read: this is a demo)

- **Only storage is blocked.** Keyboards, network adapters, phones and other non-storage devices are logged but not blocked. Blocking those needs an Endpoint Security or DriverKit system extension, and Apple has to grant the entitlements for it.
- **It isn't tamper-proof.** Any admin can stop the daemon or edit the allowlist. For real enforcement you need an Apple-signed Endpoint Security client (for example `ES_EVENT_TYPE_AUTH_MOUNT`) managed by the MDM, or a commercial DLP or device-control product.
- **Only DiskArbitration mounts are vetoed.** That covers Finder auto-mount and `diskutil mount`. A root user calling `mount` or `mount_msdos` directly gets around it.
- **Only USB-bus storage is covered.** Thunderbolt drives and the built-in SD card slot on Apple Silicon are not USB devices, so they mount normally.
- **Serials can be spoofed** by a determined attacker with programmable USB hardware.
- Wildcard (`*`) entries allow a whole product model.
- On Apple Silicon Macs, also look at the built-in **System Settings → Privacy & Security → Allow accessories to connect**.
