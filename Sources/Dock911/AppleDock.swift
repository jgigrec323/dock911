import Foundation

/// Hides Apple's Dock while Dock911 runs and puts it back exactly as it was on quit.
/// macOS still shows it during Mission Control and App Exposé whatever its settings, so it is also
/// made tiny and moved to the left edge, out of Dock911's way.
enum AppleDock {
    /// Each setting Dock911 changes, its `defaults` type and the value used while Dock911 runs.
    private static let settings: [(key: String, type: String, value: String)] = [
        ("autohide", "-bool", "true"),
        ("autohide-delay", "-float", "1000"),
        ("tilesize", "-int", "16"),
        ("orientation", "-string", "left"),
        ("magnification", "-bool", "false"),
        ("show-recents", "-bool", "false"),
    ]
    private static var keys: [String] { settings.map(\.key) }
    private static let backupKey = "appleDockBackup"

    static func hide() {
        let defaults = UserDefaults.standard
        // Only back up once: after a crash the Dock is still hidden and must not be saved as "original".
        if defaults.dictionary(forKey: backupKey) == nil {
            var backup: [String: String] = [:]
            for key in keys {
                if let value = read(key) { backup[key] = value }
            }
            defaults.set(backup, forKey: backupKey)
        }
        for setting in settings {
            run("/usr/bin/defaults", ["write", "com.apple.dock", setting.key, setting.type, setting.value])
        }
        run("/usr/bin/killall", ["Dock"])
    }

    static func restore() {
        let defaults = UserDefaults.standard
        guard let backup = defaults.dictionary(forKey: backupKey) as? [String: String] else { return }
        for setting in settings {
            if let value = backup[setting.key] {
                run("/usr/bin/defaults", ["write", "com.apple.dock", setting.key, setting.type, value])
            } else {
                run("/usr/bin/defaults", ["delete", "com.apple.dock", setting.key])
            }
        }
        defaults.removeObject(forKey: backupKey)
        run("/usr/bin/killall", ["Dock"])
    }

    /// Apps pinned in Apple's Dock, as file paths, so Dock911 starts with the same apps.
    static func pinnedApps() -> [String] { paths(in: "persistent-apps") }
    static func recentApps() -> [String] { paths(in: "recent-apps") }

    private static func paths(in key: String) -> [String] {
        guard let tiles = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? [[String: Any]] else {
            return []
        }
        return tiles.compactMap { tile in
            guard let data = tile["tile-data"] as? [String: Any],
                  let file = data["file-data"] as? [String: Any],
                  let string = file["_CFURLString"] as? String else { return nil }
            if string.hasPrefix("file://") { return URL(string: string)?.path }
            return string
        }
    }

    private static func read(_ key: String) -> String? {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["read", "com.apple.dock", key]
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        return output?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func run(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
        process.waitUntilExit()
    }
}
