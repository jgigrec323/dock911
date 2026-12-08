import AppKit
import SwiftUI

enum GlassStyle: String, CaseIterable {
    case smoked, clear, none
}

enum IconStyle: String {
    case framed, original
}

/// When the dock slides away.
enum HideMode: String {
    /// Always shown.
    case never
    /// Hidden while the active app's window reaches the dock, full screen included; shown on the desktop.
    case smart
    /// Hidden until the mouse touches the bottom of the screen.
    case always
}

/// How an open app is marked under its icon.
enum Indicator: String {
    case line, dot, none
}

struct Preset: Identifiable {
    let id: String
    let name: String
    let glass: GlassStyle
    let backgroundHex: String
    let opacity: Double
    let accentHex: String
    let border: Bool
    /// Tint and accent come from the person's wallpaper instead of the values above.
    var followsWallpaper = false

    static let wallpaper = Preset(id: "wallpaper", name: "Wallpaper", glass: .smoked, backgroundHex: "1C1D21",
                                  opacity: 0.5, accentHex: "FFFFFF", border: true, followsWallpaper: true)

    static let all: [Preset] = [
        wallpaper,
        Preset(id: "graphite", name: "Graphite", glass: .smoked, backgroundHex: "1C1D21", opacity: 0.45, accentHex: "C8834E", border: true),
        Preset(id: "liquid", name: "Liquid Glass", glass: .clear, backgroundHex: "FFFFFF", opacity: 0.04, accentHex: "FFFFFF", border: true),
        Preset(id: "midnight", name: "Midnight", glass: .smoked, backgroundHex: "0B1530", opacity: 0.55, accentHex: "5AA9FF", border: true),
        Preset(id: "aurora", name: "Aurora", glass: .smoked, backgroundHex: "0C2A2C", opacity: 0.5, accentHex: "3EE6B5", border: true),
        Preset(id: "sunset", name: "Sunset", glass: .smoked, backgroundHex: "2B1320", opacity: 0.5, accentHex: "FF7A59", border: true),
        Preset(id: "rose", name: "Rose", glass: .smoked, backgroundHex: "2A1422", opacity: 0.45, accentHex: "FF8FB8", border: true),
        Preset(id: "forest", name: "Forest", glass: .smoked, backgroundHex: "10241A", opacity: 0.5, accentHex: "7BD88F", border: true),
        Preset(id: "red", name: "Racing Red", glass: .smoked, backgroundHex: "141414", opacity: 0.5, accentHex: "E3263A", border: true),
        Preset(id: "black", name: "Black", glass: .none, backgroundHex: "0A0A0B", opacity: 0.92, accentHex: "FFFFFF", border: false),
    ]
}

/// Everything the person can change about the look and the widgets, saved in UserDefaults.
@MainActor
final class DockSettings: ObservableObject {
    private let defaults = UserDefaults.standard
    private var applyingPreset = false

    @Published var preset: String { didSet { defaults.set(preset, forKey: "preset") } }
    @Published var glass: GlassStyle { didSet { save(glass.rawValue, "glassStyle") } }
    @Published var backgroundHex: String { didSet { save(backgroundHex, "backgroundHex") } }
    @Published var opacity: Double { didSet { save(opacity, "opacity") } }
    @Published var accentHex: String { didSet { save(accentHex, "accentHex") } }
    @Published var border: Bool { didSet { save(border, "border") } }
    @Published var iconSize: Double { didSet { defaults.set(iconSize, forKey: "iconSize") } }
    /// Gap between icons, as a share of the icon size.
    @Published var iconSpacing: Double { didSet { defaults.set(iconSpacing, forKey: "iconSpacing") } }
    @Published var magnify: Bool { didSet { defaults.set(magnify, forKey: "magnify") } }
    @Published var magnifyScale: Double { didSet { defaults.set(magnifyScale, forKey: "magnifyScale") } }
    @Published var cornerRadius: Double { didSet { defaults.set(cornerRadius, forKey: "cornerRadius") } }
    @Published var indicator: Indicator { didSet { defaults.set(indicator.rawValue, forKey: "indicator") } }
    @Published var showLabels: Bool { didSet { defaults.set(showLabels, forKey: "showLabels") } }
    @Published var hideMode: HideMode { didSet { defaults.set(hideMode.rawValue, forKey: "hideMode") } }
    @Published var showClaude: Bool { didSet { defaults.set(showClaude, forKey: "showClaude") } }
    @Published var iconStyle: IconStyle { didSet { defaults.set(iconStyle.rawValue, forKey: "iconStyle") } }
    @Published var showWeather: Bool { didSet { defaults.set(showWeather, forKey: "showWeather") } }
    @Published var showSystem: Bool { didSet { defaults.set(showSystem, forKey: "showSystem") } }
    @Published var showMusic: Bool { didSet { defaults.set(showMusic, forKey: "showMusic") } }
    @Published var showPreviews: Bool { didSet { defaults.set(showPreviews, forKey: "showPreviews") } }
    /// Widget order, left to right; "apps" marks where the apps sit, so widgets before it are on the left.
    @Published var widgetLayout: [String] { didSet { defaults.set(widgetLayout, forKey: "widgetLayout") } }
    static let appsMarker = "apps"
    /// Empty means "use my location".
    @Published var city: String { didSet { defaults.set(city, forKey: "city") } }

    init() {
        let d = UserDefaults.standard
        // Version 1 had a plain glass on/off: start over from the default theme.
        if d.object(forKey: "glass") != nil {
            for key in ["glass", "preset", "backgroundHex", "opacity", "accentHex", "border"] { d.removeObject(forKey: key) }
        }
        // Earlier theme ids.
        let renamed = ["porsche": "graphite", "noir": "black", "rouge": "red"]
        if let old = d.string(forKey: "preset"), let new = renamed[old] { d.set(new, forKey: "preset") }
        d.removeObject(forKey: "autoAccent")

        let base = Preset.wallpaper
        preset = d.string(forKey: "preset") ?? base.id
        glass = GlassStyle(rawValue: d.string(forKey: "glassStyle") ?? "") ?? base.glass
        backgroundHex = d.string(forKey: "backgroundHex") ?? base.backgroundHex
        opacity = d.object(forKey: "opacity") as? Double ?? base.opacity
        accentHex = d.string(forKey: "accentHex") ?? "C8834E"
        border = d.object(forKey: "border") as? Bool ?? base.border
        iconSize = d.object(forKey: "iconSize") as? Double ?? 52
        iconSpacing = d.object(forKey: "iconSpacing") as? Double ?? 0.14
        magnify = d.object(forKey: "magnify") as? Bool ?? true
        magnifyScale = d.object(forKey: "magnifyScale") as? Double ?? 1.5
        cornerRadius = d.object(forKey: "cornerRadius") as? Double ?? 22
        indicator = Indicator(rawValue: d.string(forKey: "indicator") ?? "") ?? .line
        showLabels = d.object(forKey: "showLabels") as? Bool ?? true
        // The earlier on/off auto-hide becomes "Always".
        if let old = d.object(forKey: "autoHide") as? Bool {
            d.set(old ? HideMode.always.rawValue : HideMode.never.rawValue, forKey: "hideMode")
            d.removeObject(forKey: "autoHide")
        }
        hideMode = HideMode(rawValue: d.string(forKey: "hideMode") ?? "") ?? .smart
        showClaude = d.object(forKey: "showClaude") as? Bool ?? true
        iconStyle = IconStyle(rawValue: d.string(forKey: "iconStyle") ?? "") ?? .framed
        showWeather = d.object(forKey: "showWeather") as? Bool ?? true
        showSystem = d.object(forKey: "showSystem") as? Bool ?? true
        showMusic = d.object(forKey: "showMusic") as? Bool ?? true
        showPreviews = d.object(forKey: "showPreviews") as? Bool ?? true
        city = d.string(forKey: "city") ?? ""
        let order = [Widget.weather.rawValue, Widget.system.rawValue, Widget.claude.rawValue, Self.appsMarker, Widget.music.rawValue]
        let saved = d.stringArray(forKey: "widgetLayout") ?? order
        // Each widget and the apps exactly once, whatever an older or edited value holds.
        widgetLayout = saved.filter(order.contains).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            + order.filter { !saved.contains($0) }
    }

    // MARK: Widgets

    func isShown(_ widget: Widget) -> Bool {
        switch widget {
        case .weather: return showWeather
        case .system: return showSystem
        case .claude: return showClaude
        case .music: return showMusic
        }
    }

    func setShown(_ widget: Widget, _ shown: Bool) {
        switch widget {
        case .weather: showWeather = shown
        case .system: showSystem = shown
        case .claude: showClaude = shown
        case .music: showMusic = shown
        }
    }

    /// The widgets on one side of the apps, in order (hidden ones included).
    func widgets(left: Bool) -> [Widget] {
        let split = widgetLayout.firstIndex(of: Self.appsMarker) ?? widgetLayout.count
        let side = left ? widgetLayout[..<split] : widgetLayout[(split + 1)...]
        return side.compactMap(Widget.init(rawValue:))
    }

    func isOnLeft(_ widget: Widget) -> Bool { widgets(left: true).contains(widget) }

    /// Next to another widget: after it when the drag goes right, before it when it goes left.
    func moveWidget(_ widget: Widget, nextTo other: Widget, after: Bool) {
        var layout = widgetLayout.filter { $0 != widget.rawValue }
        guard let index = layout.firstIndex(of: other.rawValue) else { return }
        layout.insert(widget.rawValue, at: after ? index + 1 : index)
        if layout != widgetLayout { widgetLayout = layout }
    }

    /// To the other side of the apps, on the side closest to them.
    func moveWidget(_ widget: Widget, toLeft left: Bool) {
        var layout = widgetLayout.filter { $0 != widget.rawValue }
        guard let apps = layout.firstIndex(of: Self.appsMarker) else { return }
        layout.insert(widget.rawValue, at: left ? apps : apps + 1)
        if layout != widgetLayout { widgetLayout = layout }
    }

    var background: NSColor { NSColor(hex: backgroundHex) }
    var accent: NSColor { NSColor(hex: accentHex) }
    var followsWallpaper: Bool { preset == Preset.wallpaper.id }

    func apply(_ preset: Preset) {
        applyingPreset = true
        glass = preset.glass
        opacity = preset.opacity
        border = preset.border
        if !preset.followsWallpaper {
            backgroundHex = preset.backgroundHex
            accentHex = preset.accentHex
        }
        self.preset = preset.id
        applyingPreset = false
    }

    /// Colours picked from the wallpaper, used while the Wallpaper theme is on.
    func setWallpaperColors(tint: String, accent: String) {
        guard followsWallpaper, tint != backgroundHex || accent != accentHex else { return }
        applyingPreset = true
        backgroundHex = tint
        accentHex = accent
        applyingPreset = false
    }

    /// A look edited by hand turns the theme into "Custom".
    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        if !applyingPreset { preset = "custom" }
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255,
                  alpha: 1)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "000000" }
        return String(format: "%02X%02X%02X",
                      Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}
