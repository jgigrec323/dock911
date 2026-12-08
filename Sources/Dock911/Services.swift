import AppKit
import CoreImage
import CoreLocation
import IOKit.ps
import os

private let log = Logger(subsystem: "local.jean.dock911", category: "services")

// MARK: - Weather

/// Current weather from Open-Meteo (free, no account), for the person's location or the city they typed.
@MainActor
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Weather: Equatable {
        let temperature: Double
        let code: Int
        let isDay: Bool
        let high: Double
        let low: Double
        let place: String
    }

    @Published private(set) var weather: Weather?
    /// Location was refused and no city is set: the widget asks for one.
    @Published private(set) var needsCity = false

    private let settings: DockSettings
    private let locationManager = CLLocationManager()
    private var askedForLocation = false
    private var timer: Timer?

    init(settings: DockSettings) {
        self.settings = settings
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        let timer = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        refresh()
    }

    @objc func refresh() {
        let city = settings.city.trimmingCharacters(in: .whitespaces)
        if !city.isEmpty {
            Task { await fetchCity(city) }
            return
        }
        switch locationManager.authorizationStatus {
        case .notDetermined:
            guard !askedForLocation else { return }
            askedForLocation = true
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            needsCity = weather == nil
        default:
            locationManager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        Task { @MainActor in
            let place = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude))
            await self.fetch(latitude: latitude, longitude: longitude, place: place?.first?.locality ?? "")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.needsCity = self.weather == nil }
    }

    private func fetchCity(_ city: String) async {
        struct Results: Decodable {
            struct Place: Decodable { let name: String; let latitude: Double; let longitude: Double }
            let results: [Place]?
        }
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1"),
                                 .init(name: "language", value: "en")]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let place = try? JSONDecoder().decode(Results.self, from: data).results?.first else { return }
        await fetch(latitude: place.latitude, longitude: place.longitude, place: place.name)
    }

    private func fetch(latitude: Double, longitude: Double, place: String) async {
        struct Response: Decodable {
            struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
            struct Daily: Decodable { let temperature_2m_max: [Double]; let temperature_2m_min: [Double] }
            let current: Current
            let daily: Daily
        }
        let address = "https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)"
            + "&current=temperature_2m,weather_code,is_day&daily=temperature_2m_max,temperature_2m_min"
            + "&timezone=auto&forecast_days=1"
        guard let url = URL(string: address),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let response = try? JSONDecoder().decode(Response.self, from: data) else { return }
        needsCity = false
        weather = Weather(temperature: response.current.temperature_2m,
                          code: response.current.weather_code,
                          isDay: response.current.is_day == 1,
                          high: response.daily.temperature_2m_max.first ?? response.current.temperature_2m,
                          low: response.daily.temperature_2m_min.first ?? response.current.temperature_2m,
                          place: place)
    }
}

extension WeatherService.Weather {
    /// SF Symbol for a WMO weather code.
    var symbol: String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    var summary: String {
        switch code {
        case 0: return isDay ? "Sunny" : "Clear"
        case 1, 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67, 80...82: return "Rain"
        case 71...77, 85, 86: return "Snow"
        case 95...99: return "Thunderstorm"
        default: return ""
        }
    }
}

// MARK: - Battery, processor, memory

/// Percentages are whole numbers and only published when they change, so the dock redraws as little as possible.
@MainActor
final class SystemStats: ObservableObject {
    @Published private(set) var battery: Int?
    @Published private(set) var charging = false
    @Published private(set) var cpu = 0
    @Published private(set) var memory = 0

    private let host = mach_host_self()
    private var lastTicks: [UInt32] = []
    private var timer: Timer?

    init() {
        sample()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample() {
        sampleCPU()
        sampleMemory()
        sampleBattery()
    }

    private func sampleCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
        defer { lastTicks = ticks }
        guard lastTicks.count == 4 else { return }
        let delta = zip(ticks, lastTicks).map { Double($0 &- $1) }
        let total = delta.reduce(0, +)
        guard total > 0 else { return }
        let percent = Int(((total - delta[2]) / total * 100).rounded())
        if percent != cpu { cpu = percent }
    }

    /// Same "memory used" as Activity Monitor: app memory + wired + compressed.
    private func sampleMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return }
        let pages = Double(stats.internal_page_count) - Double(stats.purgeable_count)
            + Double(stats.wire_count) + Double(stats.compressor_page_count)
        let percent = Int((min(pages * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory), 1) * 100).rounded())
        if percent != memory { memory = percent }
    }

    private func sampleBattery() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let percent = current * 100 / max
            let onPower = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            if percent != battery { battery = percent }
            if onPower != charging { charging = onPower }
            return
        }
        if battery != nil { battery = nil }
    }
}

// MARK: - Claude Code session

/// The 5-hour session and weekly limits of the Claude plan. Claude Code hands them to its status line,
/// which saves one file per session (~/.claude/dock911-statusline.sh). A session that has been idle for
/// hours still holds its old numbers, so the freshest is the session that last talked to Claude.
@MainActor
final class ClaudeUsage: ObservableObject {
    struct Usage: Equatable {
        let session: Int
        let sessionReset: Date?
        let week: Int?
    }

    @Published private(set) var usage: Usage?

    private static let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/dock911-status")
    private var timer: Timer?

    init() {
        read()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private struct Saved: Decodable {
        struct Window: Decodable { let used_percentage: Double; let resets_at: Double }
        struct Limits: Decodable { let five_hour: Window?; let seven_day: Window? }
        let rate_limits: Limits
        let transcript_path: String?
    }

    private func read() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var freshest: (date: Date, limits: Saved.Limits)?
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let saved = try? JSONDecoder().decode(Saved.self, from: data) else { continue }
            // The transcript is written on every exchange with Claude: its date is when these numbers arrived.
            let transcriptDate = saved.transcript_path
                .flatMap { try? fm.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
            let date = transcriptDate ?? (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date < Date().addingTimeInterval(-8 * 24 * 3600) {
                try? fm.removeItem(at: file) // a week-old session tells nothing about this week
                continue
            }
            if freshest == nil || date > freshest!.date { freshest = (date, saved.rate_limits) }
        }
        guard let limits = freshest?.limits else {
            if usage != nil { usage = nil }
            return
        }
        let now = Date().timeIntervalSince1970
        // Once a window resets, nothing has been used in the new one yet.
        let session = limits.five_hour.flatMap { $0.resets_at > now ? $0 : nil }
        let week = limits.seven_day.flatMap { $0.resets_at > now ? $0 : nil }
        let new = Usage(session: Int((session?.used_percentage ?? 0).rounded()),
                        sessionReset: session.map { Date(timeIntervalSince1970: $0.resets_at) },
                        week: week.map { Int($0.used_percentage.rounded()) })
        if new != usage { usage = new }
    }
}
