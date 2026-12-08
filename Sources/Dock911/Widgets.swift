import AppKit
import SwiftUI

struct WidgetTile: View {
    let widget: Widget
    @ObservedObject var model: DockModel
    @ObservedObject var settings: DockSettings
    let services: Services

    var body: some View {
        let unit = model.unit
        let accent = Color(nsColor: settings.accent)
        GlassTile(cornerRadius: max(settings.cornerRadius - 8, 8) * unit) {
            switch widget {
            case .weather:
                WeatherWidget(weather: services.weather, unit: unit, openSettings: model.openSettings)
            case .system:
                SystemWidget(stats: services.system, unit: unit, accent: accent)
                    .onTapGesture { openApp("/System/Applications/Utilities/Activity Monitor.app") }
            case .claude:
                ClaudeWidget(claude: services.claude, unit: unit, accent: accent)
            case .music:
                MusicWidget(nowPlaying: services.nowPlaying, lyrics: services.lyrics, unit: unit, accent: accent)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
        .opacity(model.draggingWidget == widget ? 0.5 : 1)
        // Like an app icon: drag to move, pull up and away to remove.
        .gesture(DragGesture(minimumDistance: 6)
            .onChanged { _ in
                if model.draggingWidget == nil { model.beginDrag(widget) }
                model.widgetDragMoved()
            }
            .onEnded { value in
                if value.translation.height < -model.iconSize * 1.5 { settings.setShown(widget, false) }
                model.endDrag()
            })
        .contextMenu {
            Button("Remove Widget") { settings.setShown(widget, false) }
            Divider()
            Button("Dock Settings…") { model.openSettings() }
        }
    }

    private func openApp(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}

// MARK: - Weather

private struct WeatherWidget: View {
    @ObservedObject var weather: WeatherService
    let unit: CGFloat
    let openSettings: () -> Void

    var body: some View {
        Group {
            if let current = weather.weather {
                HStack(spacing: 8 * unit) {
                    Image(systemName: current.symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 24 * unit))
                        .frame(width: 30 * unit)
                    VStack(alignment: .leading, spacing: 1 * unit) {
                        Text("\(Int(current.temperature.rounded()))°")
                            .font(.system(size: 21 * unit, weight: .semibold, design: .rounded).monospacedDigit())
                        Text(current.place.isEmpty ? current.summary : current.place)
                            .font(.system(size: 10 * unit, weight: .medium))
                            .lineLimit(1)
                            .opacity(0.65)
                    }
                }
                .help("\(current.summary) · max \(Int(current.high.rounded()))° · min \(Int(current.low.rounded()))°")
                .onTapGesture { openWeatherApp() }
            } else if weather.needsCity {
                VStack(spacing: 2 * unit) {
                    Image(systemName: "location.slash").font(.system(size: 16 * unit))
                    Text("Set your city").font(.system(size: 10 * unit, weight: .medium)).opacity(0.75)
                }
                .onTapGesture { openSettings() }
            } else {
                Image(systemName: "cloud.sun").font(.system(size: 20 * unit)).opacity(0.4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func openWeatherApp() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Weather.app"),
                                           configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }
}

// MARK: - Battery, processor, memory

private struct SystemWidget: View {
    @ObservedObject var stats: SystemStats
    let unit: CGFloat
    let accent: Color

    var body: some View {
        HStack(spacing: 18 * unit) {
            if let battery = stats.battery {
                let low = battery <= 20 && !stats.charging
                Ring(value: Double(battery) / 100, number: battery, caption: "BAT",
                     symbol: stats.charging ? "bolt.fill" : nil, color: low ? .red : .green, unit: unit)
            }
            Ring(value: Double(stats.cpu) / 100, number: stats.cpu, caption: "CPU", color: accent, unit: unit)
            Ring(value: Double(stats.memory) / 100, number: stats.memory, caption: "RAM", color: accent, unit: unit)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .help("Battery · CPU · Memory")
    }
}

/// A thin ring with the number inside and a short caption under it.
private struct Ring: View {
    let value: Double
    let number: Int
    let caption: String
    var symbol: String? = nil
    let color: Color
    let unit: CGFloat

    var body: some View {
        VStack(spacing: 4 * unit) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 2.5 * unit)
                Circle()
                    .trim(from: 0, to: max(min(value, 1), 0.02))
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5 * unit, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: color.opacity(0.5), radius: 2)
                Text("\(number)")
                    .font(.system(size: 9 * unit, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .frame(width: 26 * unit, height: 26 * unit)
            HStack(spacing: 1.5 * unit) {
                if let symbol { Image(systemName: symbol) }
                Text(caption).tracking(0.4)
            }
            .font(.system(size: 7.5 * unit, weight: .semibold))
            .opacity(0.55)
            .fixedSize()
        }
    }
}

// MARK: - Claude Code session

private struct ClaudeWidget: View {
    @ObservedObject var claude: ClaudeUsage
    let unit: CGFloat
    let accent: Color

    var body: some View {
        HStack(spacing: 12 * unit) {
            Image(systemName: "sparkle")
                .font(.system(size: 17 * unit, weight: .semibold))
                .foregroundStyle(accent)
            if let usage = claude.usage {
                VStack(spacing: 9 * unit) {
                    UsageBar(title: "Session", percent: usage.session, accent: accent, unit: unit)
                    if let week = usage.week {
                        UsageBar(title: "Week", percent: week, accent: accent, unit: unit)
                    }
                }
            } else {
                Text("Open Claude Code")
                    .font(.system(size: 10 * unit, weight: .medium))
                    .opacity(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .help(helpText)
    }

    private var helpText: String {
        guard let usage = claude.usage else { return "Claude Code: start a session to see your usage" }
        var text = "Claude limit used · 5-hour session: \(usage.session)%"
        if let reset = usage.sessionReset {
            text += " (resets at \(reset.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))))"
        }
        if let week = usage.week { text += " · week: \(week)%" }
        return text
    }

    /// "Session ▓▓▓░░ 31 %": what is measured, how full it is, the number.
    private struct UsageBar: View {
        let title: String
        let percent: Int
        let accent: Color
        let unit: CGFloat

        var body: some View {
            // Red once most of a limit is gone, so it is noticed before it hits.
            let color = percent >= 80 ? Color.red : accent
            HStack(spacing: 6 * unit) {
                Text(title)
                    .frame(width: 46 * unit, alignment: .leading)
                    .opacity(0.7)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(color)
                            .frame(width: geometry.size.width * min(Double(percent) / 100, 1))
                            .shadow(color: color.opacity(0.6), radius: 2)
                    }
                }
                .frame(height: 4 * unit)
                Text("\(percent)%")
                    .frame(width: 30 * unit, alignment: .trailing)
            }
            .font(.system(size: 10 * unit, weight: .semibold).monospacedDigit())
        }
    }
}

// MARK: - Music

private struct MusicWidget: View {
    @ObservedObject var nowPlaying: NowPlaying
    @ObservedObject var lyrics: Lyrics
    let unit: CGFloat
    let accent: Color
    /// Where the progress bar is being dragged, 0…1, while seeking.
    @State private var scrub: Double?

    var body: some View {
        if let track = nowPlaying.track {
            HStack(spacing: 9 * unit) {
                cover
                    .frame(width: 40 * unit, height: 40 * unit)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * unit, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                    .onTapGesture { nowPlaying.openPlayer() }

                VStack(alignment: .leading, spacing: 3 * unit) {
                    HStack(spacing: 5 * unit) {
                        Text(track.name)
                            .font(.system(size: 12 * unit, weight: .semibold))
                            .lineLimit(1)
                        if nowPlaying.isPlaying { Equalizer(color: accent, unit: unit) }
                    }
                    // While seeking, the artist makes way for the time being aimed at.
                    Text(scrub.map { "\(Self.time($0 * track.duration)) / \(Self.time(track.duration))" } ?? track.artist)
                        .font(.system(size: 10.5 * unit, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                        .opacity(0.65)
                    Progress(nowPlaying: nowPlaying, duration: track.duration, accent: accent, unit: unit,
                             scrub: scrub)
                        .overlay { seekArea(duration: track.duration) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 0) {
                    ControlButton(symbol: "backward.fill", size: 11 * unit, unit: unit) { nowPlaying.previous() }
                    ControlButton(symbol: nowPlaying.isPlaying ? "pause.fill" : "play.fill", size: 15 * unit, unit: unit) {
                        nowPlaying.playPause()
                    }
                    ControlButton(symbol: "forward.fill", size: 11 * unit, unit: unit) { nowPlaying.next() }
                    // Lyrics: the microphone lights up while the lyrics strip is open.
                    ControlButton(symbol: "music.mic", size: 12 * unit, unit: unit) { lyrics.isOpen.toggle() }
                        .foregroundStyle(lyrics.isOpen ? accent : .white)
                        .help(lyrics.isOpen ? "Hide lyrics" : "Show lyrics")
                }
            }
            .padding(.horizontal, 6 * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // The cover, blurred, tints the tile with the song's colours.
                if let blurred = nowPlaying.blurredArtwork {
                    Image(nsImage: blurred).resizable().scaledToFill().opacity(0.5)
                }
            }
            .animation(.easeOut(duration: 0.4), value: nowPlaying.artwork)
        }
    }

    /// A taller invisible strip over the thin bar, so it is easy to hit: click or drag seeks.
    private func seekArea(duration: Double) -> some View {
        GeometryReader { geometry in
            let fraction = { (x: CGFloat) in min(max(Double(x / max(geometry.size.width, 1)), 0), 1) }
            Color.clear
                .frame(height: 16 * unit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { scrub = fraction($0.location.x) }
                    .onEnded { value in
                        if duration > 0 { nowPlaying.seek(to: fraction(value.location.x) * duration) }
                        scrub = nil
                    })
        }
    }

    private static func time(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @ViewBuilder private var cover: some View {
        if let artwork = nowPlaying.artwork {
            Image(nsImage: artwork).resizable().scaledToFill()
        } else {
            ZStack {
                Color.white.opacity(0.1)
                Image(systemName: "music.note").font(.system(size: 16 * unit)).opacity(0.6)
            }
        }
    }

    /// Core Animation slides the bar to the end of the song, so the app redraws nothing while it plays.
    private struct Progress: NSViewRepresentable {
        @ObservedObject var nowPlaying: NowPlaying
        let duration: Double
        let accent: Color
        let unit: CGFloat
        let scrub: Double?

        final class Coordinator { var key = "" }
        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeNSView(context: Context) -> ProgressView {
            let view = ProgressView()
            view.fill.backgroundColor = NSColor(accent).cgColor
            return view
        }

        func updateNSView(_ view: ProgressView, context: Context) {
            view.fill.backgroundColor = NSColor(accent).cgColor
            view.scrubbing = scrub != nil
            if let scrub {
                context.coordinator.key = "scrub"
                view.show(fraction: scrub, remaining: nil)
                return
            }
            let key = "\(nowPlaying.track?.id ?? "")|\(nowPlaying.isPlaying)|\(nowPlaying.positionDate.timeIntervalSince1970)|\(duration)"
            guard key != context.coordinator.key else { return }
            context.coordinator.key = key
            let position = nowPlaying.position(at: Date())
            view.show(fraction: duration > 0 ? min(position / duration, 1) : 0,
                      remaining: nowPlaying.isPlaying ? max(duration - position, 0) : nil)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProgressView, context: Context) -> CGSize? {
            CGSize(width: proposal.width ?? 100, height: 5 * unit)
        }
    }

    final class ProgressView: NSView {
        let track = CALayer()
        let fill = CALayer()
        /// Thicker while the mouse is on it or it is dragged, to show it can be. An AppKit tracking area,
        /// as SwiftUI's hover doesn't fire in the dock, which is never the active window.
        var scrubbing = false { didSet { if scrubbing != oldValue { needsLayout = true } } }
        private var hovering = false { didSet { if hovering != oldValue { needsLayout = true } } }
        private var thick: Bool { hovering || scrubbing }
        private let exitWatcher = HoverExitWatcher()
        private var hoverRect: NSRect { bounds.insetBy(dx: 0, dy: -6) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            // As tall as the invisible seek area around the bar.
            addTrackingArea(NSTrackingArea(rect: hoverRect,
                                           options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            hovering = true
            exitWatcher.start(self, rect: { [unowned self] in hoverRect }) { [weak self] in self?.hovering = false }
        }

        override func mouseExited(with event: NSEvent) {
            exitWatcher.stop()
            hovering = false
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            track.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
            fill.anchorPoint = CGPoint(x: 0, y: 0.5)
            layer?.addSublayer(track)
            layer?.addSublayer(fill)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.15)
            let height = thick ? bounds.height : bounds.height * 0.6
            let bar = CGRect(x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
            track.frame = bar
            track.cornerRadius = height / 2
            fill.bounds = CGRect(origin: .zero, size: bar.size)
            fill.position = CGPoint(x: 0, y: bounds.midY)
            fill.cornerRadius = height / 2
            CATransaction.commit()
        }

        func show(fraction: Double, remaining: Double?) {
            fill.removeAnimation(forKey: "progress")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.transform = CATransform3DMakeScale(fraction, 1, 1)
            CATransaction.commit()
            guard let remaining, remaining > 0 else { return }
            let animation = CABasicAnimation(keyPath: "transform.scale.x")
            animation.fromValue = fraction
            animation.toValue = 1
            animation.duration = remaining
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            fill.add(animation, forKey: "progress")
        }
    }

    /// A tap gesture, not a Button: the dock never takes focus, and a Button there can ignore the click.
    private struct ControlButton: View {
        let symbol: String
        let size: CGFloat
        let unit: CGFloat
        let action: () -> Void
        @State private var pressed = false
        @State private var hovered = false

        var body: some View {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
                .scaleEffect(pressed ? 0.8 : 1)
                .opacity(pressed ? 0.6 : 1)
                .frame(width: 28 * unit, height: 34 * unit)
                // A soft rounded light under the button on hover, as macOS buttons do: it says "clickable".
                .background(RoundedRectangle(cornerRadius: 8 * unit, style: .continuous)
                    .fill(.white.opacity(hovered ? 0.18 : 0))
                    .padding(.vertical, 3 * unit))
                .contentShape(Rectangle())
                .onTrackedHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside } }
                .onTapGesture {
                    action()
                    withAnimation(.spring(response: 0.15, dampingFraction: 0.6)) { pressed = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { pressed = false }
                    }
                }
        }
    }

    /// Three bars dancing while the song plays. Core Animation runs them outside the app, so they cost nothing.
    private struct Equalizer: NSViewRepresentable {
        let color: Color
        let unit: CGFloat

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.wantsLayer = true
            let bar = 2 * unit, gap = 1.5 * unit, height = 10 * unit
            for (index, (duration, low)) in [(0.45, 0.35), (0.6, 0.5), (0.5, 0.3)].enumerated() {
                let layer = CALayer()
                layer.backgroundColor = NSColor(color).cgColor
                layer.cornerRadius = bar / 2
                layer.anchorPoint = CGPoint(x: 0.5, y: 0)
                layer.frame = CGRect(x: CGFloat(index) * (bar + gap), y: 0, width: bar, height: height)
                let animation = CABasicAnimation(keyPath: "transform.scale.y")
                animation.fromValue = low
                animation.toValue = 1
                animation.duration = duration
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(animation, forKey: "bounce")
                view.layer?.addSublayer(layer)
            }
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {}

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
            CGSize(width: 3 * 2 * unit + 2 * 1.5 * unit, height: 10 * unit)
        }
    }
}
