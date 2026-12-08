import Foundation
import os

/// Logs to stdout and to the unified log (view in Console.app, subsystem com.local.usbguard).
enum Log {
    private static let logger = Logger(subsystem: "com.local.usbguard", category: "events")
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withSpaceBetweenDateAndTime]
        f.timeZone = .current
        return f
    }()

    static func info(_ message: String) {
        print("\(formatter.string(from: Date()))  \(message)")
        logger.info("\(message, privacy: .public)")
    }

    static func warn(_ message: String) {
        print("\(formatter.string(from: Date()))  \(message)")
        logger.warning("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
        logger.error("\(message, privacy: .public)")
    }
}
