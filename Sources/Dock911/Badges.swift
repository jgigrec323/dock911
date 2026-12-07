import AppKit

/// The red counters apps put on their Dock icon ("17" on Teams). LaunchServices keeps them as each
/// app's StatusLabel, which `lsappinfo` reads without any permission.
@MainActor
final class BadgeWatcher: ObservableObject {
    /// App path → label, only for apps showing one.
    @Published private(set) var labels: [String: String] = [:]

    private let queue = DispatchQueue(label: "dock911.badges", qos: .utility)
    private var timer: Timer?

    init() {
        refresh()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleURL.map { (pid: app.processIdentifier, path: $0.path) } }
        queue.async {
            var found: [String: String] = [:]
            for app in apps {
                if let label = Self.label(pid: app.pid) { found[app.path] = label }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, found != self.labels else { return }
                self.labels = found
            }
        }
    }

    /// `"StatusLabel"={ "label"="17" }` → "17"; apps without a badge print `[ NULL ]`.
    private nonisolated static func label(pid: pid_t) -> String? {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
        process.arguments = ["info", "-only", "StatusLabel", String(pid)]
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard let start = output.range(of: "\"label\"=\"")?.upperBound,
              let end = output[start...].firstIndex(of: "\"") else { return nil }
        let label = String(output[start..<end])
        return label.isEmpty ? nil : label
    }
}
