import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: DockSettings
    @ObservedObject var lyrics: Lyrics
    let onQuit: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var wallpaper: NSImage? = NSScreen.main
        .flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        .flatMap { NSImage(contentsOf: $0) }

    private let columns = Array(repeating: GridItem(.fixed(76), spacing: 10), count: 5)

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Preset.all) { preset in
                        PresetSwatch(preset: preset, wallpaper: wallpaper, selected: settings.preset == preset.id)
                            .onTapGesture { settings.apply(preset) }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Theme")
            } footer: {
                if settings.followsWallpaper {
                    Text("The glass and accent colors follow your wallpaper.")
                } else if settings.preset == "custom" {
                    Text("Custom: your own colors below.")
                }
            }

            Section("Dock") {
                Picker("Hide the Dock", selection: $settings.hideMode) {
                    Text("Never").tag(HideMode.never)
                    Text("When a window covers it").tag(HideMode.smart)
                    Text("Always").tag(HideMode.always)
                }
                Toggle("Show app names on hover", isOn: $settings.showLabels)
                Toggle("Window previews on hover", isOn: $settings.showPreviews)
                Picker("Open apps", selection: $settings.indicator) {
                    Text("Line").tag(Indicator.line)
                    Text("Dot").tag(Indicator.dot)
                    Text("Hidden").tag(Indicator.none)
                }
                .pickerStyle(.segmented)
                Picker("Icons", selection: $settings.iconStyle) {
                    Text("Framed").tag(IconStyle.framed)
                    Text("Original").tag(IconStyle.original)
                }
                .pickerStyle(.segmented)
            }

            Section("Widgets") {
                Toggle("Music player: Spotify or Apple Music (while a song is loaded)", isOn: $settings.showMusic)
                Toggle("Weather", isOn: $settings.showWeather)
                if settings.showWeather {
                    TextField("City", text: $settings.city, prompt: Text("Automatic, from your location"))
                }
                Toggle("Battery, CPU and memory", isOn: $settings.showSystem)
                Toggle("Claude Code usage", isOn: $settings.showClaude)
            }

            Section("Lyrics") {
                LabeledContent("Text size") { Slider(value: $lyrics.textScale, in: Lyrics.textScaleRange) }
                LabeledContent("Width") { Slider(value: $lyrics.width, in: Lyrics.widthRange) }
            }

            Section("Colors") {
                Picker("Glass", selection: $settings.glass) {
                    Text("Smoked").tag(GlassStyle.smoked)
                    Text("Clear").tag(GlassStyle.clear)
                    Text("None").tag(GlassStyle.none)
                }
                .pickerStyle(.segmented)
                ColorPicker("Tint", selection: color(\.backgroundHex), supportsOpacity: false)
                LabeledContent("Tint strength") { Slider(value: $settings.opacity, in: 0...1) }
                ColorPicker("Accent", selection: color(\.accentHex), supportsOpacity: false)
                Toggle("Border", isOn: $settings.border)
            }

            Section("Size") {
                LabeledContent("Icon size") { Slider(value: $settings.iconSize, in: 36...80) }
                LabeledContent("Spacing") { Slider(value: $settings.iconSpacing, in: 0.04...0.3) }
                Toggle("Magnify on hover", isOn: $settings.magnify)
                if settings.magnify {
                    LabeledContent("Magnification") { Slider(value: $settings.magnifyScale, in: 1.2...2.0) }
                }
                LabeledContent("Corner radius") { Slider(value: $settings.cornerRadius, in: 0...30) }
            }

            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    }
                Button("Quit and Restore Apple's Dock", action: onQuit)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 620)
    }

    private func color(_ keyPath: ReferenceWritableKeyPath<DockSettings, String>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: settings[keyPath: keyPath])) },
            set: { settings[keyPath: keyPath] = NSColor($0).hexString }
        )
    }
}

/// A tiny dock on a tiny desktop, in the theme's colours. The Wallpaper theme shows the person's own wallpaper.
private struct PresetSwatch: View {
    let preset: Preset
    let wallpaper: NSImage?
    let selected: Bool

    var body: some View {
        let accent = Color(nsColor: NSColor(hex: preset.accentHex))
        VStack(spacing: 5) {
            ZStack(alignment: .bottom) {
                desktop
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(tint.opacity(preset.glass == .clear ? 0.15 : max(preset.opacity, 0.55))))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(preset.followsWallpaper ? .white.opacity(0.5) : accent.opacity(preset.border ? 0.7 : 0), lineWidth: 1))
                    .overlay(alignment: .bottom) {
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { _ in
                                Capsule().fill(preset.followsWallpaper ? .white : accent).frame(width: 6, height: 2)
                            }
                        }
                        .padding(.bottom, 2)
                    }
                    .frame(width: 58, height: 14)
                    .padding(.bottom, 5)
            }
            .frame(width: 76, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2.5 : 1))
            Text(preset.name)
                .font(.caption)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    private var tint: Color { Color(nsColor: NSColor(hex: preset.backgroundHex)) }

    @ViewBuilder private var desktop: some View {
        if preset.followsWallpaper, let wallpaper {
            Image(nsImage: wallpaper).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [Color(nsColor: NSColor(hex: "5E6E82")), Color(nsColor: NSColor(hex: "2C3440"))],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}
