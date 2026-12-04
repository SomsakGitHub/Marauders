//
//  AppLogStore.swift
//  Marauders
//

import Foundation
import Observation
import os

enum AppLogLevel: String, Sendable {
    case debug = "DEBUG"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

struct AppLogEntry: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let level: AppLogLevel
    let category: String
    let message: String

    var formatted: String {
        let stamp = AppLogEntry.formatter.string(from: date)
        return "[\(stamp)] [\(level.rawValue)] [\(category)] \(message)"
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}

@MainActor
@Observable
final class AppLogStore {
    static let shared = AppLogStore()

    private(set) var entries: [AppLogEntry] = []
    private let maxEntries = 250

    /// The app logs to `shared`. A test may make a store of its own, which nothing else writes to.
    init() {}

    func debug(_ category: String, _ message: String) {
        append(.debug, category: category, message: message)
    }

    func info(_ category: String, _ message: String) {
        append(.info, category: category, message: message)
    }

    func warning(_ category: String, _ message: String) {
        append(.warning, category: category, message: message)
    }

    func error(_ category: String, _ message: String) {
        append(.error, category: category, message: message)
    }

    func clear() {
        entries.removeAll()
        info("app", "log cleared")
    }

    var exportText: String {
        if entries.isEmpty {
            return "(no logs)"
        }
        return entries.map(\.formatted).joined(separator: "\n")
    }

    private func append(_ level: AppLogLevel, category: String, message: String) {
        let entry = AppLogEntry(date: Date(), level: level, category: category, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }

        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Marauders", category: category)
        switch level {
        case .debug:
            logger.debug("\(message, privacy: .public)")
        case .info:
            logger.info("\(message, privacy: .public)")
        case .warning:
            logger.warning("\(message, privacy: .public)")
        case .error:
            logger.error("\(message, privacy: .public)")
        }
    }
}

enum AppLog {
    static let launchUptime = ProcessInfo.processInfo.systemUptime

    static func timing(_ stage: String, since start: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        let message =
            "\(stage) durationMs=\(Int((now - start) * 1000)) sinceLaunchMs=\(Int((now - launchUptime) * 1000))"
        info("startup.timing", message)
        #if DEBUG
            print("[startup.timing] \(message)")
        #endif
    }

    /// Logs the id of the clip in play, so Xcode's console says which one it is. It goes through `debug` like the other
    /// player lines (`prepared item`), which Xcode shows on a phone Run too: a Run of the Production scheme is a
    /// `Release-Production` build with no DEBUG, so a `print` behind `#if DEBUG` is not in it. The id is lowercase, the
    /// way the Worker compares ids. `surface` names the player: "feed" or "player".
    ///
    /// `store` is where the line goes: the app's own log, unless a test hands it a store of its own, which no other test
    /// writes to.
    static func logPlaying(clip id: UUID, in surface: String, store: AppLogStore? = nil) {
        let message = playingMessage(clip: id, in: surface)
        Task { @MainActor in
            (store ?? AppLogStore.shared).debug("player", message)
        }
    }

    /// The words of `logPlaying`'s line.
    static func playingMessage(clip id: UUID, in surface: String) -> String {
        "[\(surface).playing] clip=\(id.uuidString.lowercased())"
    }

    static func debug(_ category: String, _ message: String) {
        #if DEBUG
            if category == "startup.cache" { print("[startup.cache] \(message)") }
        #endif
        Task { @MainActor in
            AppLogStore.shared.debug(category, message)
        }
    }

    static func info(_ category: String, _ message: String) {
        #if DEBUG
            if category == "startup.cache" { print("[startup.cache] \(message)") }
        #endif
        Task { @MainActor in
            AppLogStore.shared.info(category, message)
        }
    }

    static func warning(_ category: String, _ message: String) {
        Task { @MainActor in
            AppLogStore.shared.warning(category, message)
        }
    }

    static func error(_ category: String, _ message: String) {
        Task { @MainActor in
            AppLogStore.shared.error(category, message)
        }
    }
}
