import AppKit
import SwiftUI

struct DockView: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: DockSettings
    let services: Services

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            bar.padding(.bottom, DockLayout.bottomMargin)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bar: some View {
        let scales = model.scales()
        let hovered = model.hoveredIndex()
        return HStack(alignment: .bottom, spacing: model.spacing) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                switch item.kind {
                case .widget(let widget):
                    WidgetTile(widget: widget, model: model, settings: settings, services: services)
                        .frame(width: model.baseWidth(item), height: model.iconSize)
                        .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                default:
                    DockItemView(model: model, settings: settings, badges: model.badges, item: item,
                                 scale: scales[index], isHovered: hovered == index && model.previewedID != item.id)
                }
            }
        }
        .padding(model.padding)
        .background(alignment: .bottom) {
            GlassBar(settings: settings)
                .frame(height: model.barHeight)
                .contextMenu {
                    WidgetsMenu(settings: settings)
                    Divider()
                    Button("Dock Settings…") { model.openSettings() }
                }
                .onDrop(of: [.fileURL], delegate: ItemDropDelegate(item: nil, model: model))
        }
        // A spring that follows the mouse makes the magnification feel fluid.
        .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.82), value: model.hoverX)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.items)
    }
}

/// A "Widgets" section with a check next to each one shown: removed widgets come back from here.
/// A section, not a submenu: submenus don't open from the dock, which never takes focus.
struct WidgetsMenu: View {
    @ObservedObject var settings: DockSettings

    var body: some View {
        Section("Widgets") {
            ForEach(Widget.allCases, id: \.self) { widget in
                Toggle(widget.title, isOn: Binding(get: { settings.isShown(widget) },
                                                   set: { settings.setShown(widget, $0) }))
            }
        }
    }
}

struct Services {
    let nowPlaying: NowPlaying
    let lyrics: Lyrics
    let weather: WeatherService
    let system: SystemStats
    let claude: ClaudeUsage
}

private struct DockItemView: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: DockSettings
    @ObservedObject var badges: BadgeWatcher
    let item: DockItem
    let scale: CGFloat
    let isHovered: Bool

    var body: some View {
        if item.kind == .separator {
            Separator(model: model, settings: settings)
        } else {
            let size = model.iconSize * scale
            let path = item.url?.path ?? ""
            let accent = Color(nsColor: settings.accent)
            Image(nsImage: model.icon(for: item))
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(settings.iconStyle == .framed ? 0 : 0.3), radius: 4, y: 3)
                .modifier(Bounce(active: model.launching.contains(path), height: model.iconSize * 0.4))
                .overlay(alignment: .top) {
                    if isHovered && settings.showLabels {
                        GlassLabel(text: item.name)
                            .offset(y: -38)
                            .transition(.opacity.combined(with: .offset(y: 4)))
                    }
                }
                .overlay(alignment: .bottom) {
                    if model.runningPaths.contains(path) && settings.indicator != .none {
                        let dot = settings.indicator == .dot
                        Capsule()
                            .fill(accent)
                            .frame(width: dot ? 5 : model.iconSize * 0.22, height: dot ? 5 : 3)
                            .shadow(color: accent.opacity(0.9), radius: 4)
                            .offset(y: model.padding * 0.62)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let label = badges.labels[path] {
                        Badge(label: label, size: size)
                            .offset(x: size * 0.08, y: -size * 0.06)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .opacity(model.draggingPath == path ? 0.4 : 1)
                .contentShape(Rectangle())
                .onTapGesture { model.open(item) }
                // A plain drag gesture, not onDrag: the dock never takes focus, so AppKit won't start a drag session.
                .gesture(DragGesture(minimumDistance: 6)
                    .onChanged { _ in
                        if model.draggingPath == nil { model.beginDrag(item) }
                        model.dragMoved()
                    }
                    .onEnded { value in
                        // Pulled well above the dock and let go: off the dock, like Apple's.
                        if value.translation.height < -model.iconSize * 1.5 && item.isPinned {
                            model.setPinned(item, false)
                        }
                        model.endDrag()
                    })
                .onDrop(of: [.fileURL], delegate: ItemDropDelegate(item: item, model: model))
                .contextMenu { menu }
        }
    }

    @ViewBuilder private var menu: some View {
        if item.kind == .trash {
            Button("Open") { model.open(item) }
        } else {
            let path = item.url?.path ?? ""
            if model.runningPaths.contains(path) {
                Button("Quit") { model.quit(item) }
            } else {
                Button("Open") { model.open(item) }
            }
            Divider()
            if path != DockModel.finderPath {
                if item.isPinned {
                    Button("Remove from Dock") { model.setPinned(item, false) }
                    if model.canMove(item, by: -1) { Button("Move Left") { model.move(item, by: -1) } }
                    if model.canMove(item, by: 1) { Button("Move Right") { model.move(item, by: 1) } }
                } else {
                    Button("Keep in Dock") { model.setPinned(item, true) }
                }
            }
            Button("Change Icon…") { model.chooseIcon(for: item) }
            if model.hasCustomIcon(item) {
                Button("Restore Original Icon") { model.resetIcon(for: item) }
            }
            Button("Show in Finder") { model.revealInFinder(item) }
        }
        Divider()
        Button("Dock Settings…") { model.openSettings() }
    }
}

/// Dragging a separator up or down resizes the dock, like Apple's.
private struct Separator: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings: DockSettings
    @State private var startSize: Double?
    @State private var startMouseY: CGFloat = 0

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [.white.opacity(0.05), .white.opacity(startSize == nil ? 0.35 : 0.8), .white.opacity(0.05)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: startSize == nil ? 1 : 2, height: model.iconSize * 0.8)
            .frame(width: DockLayout.separatorWidth, height: model.iconSize)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            // The panel changes height while the dock grows, so the drag is measured on the screen, not in the view.
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    if startSize == nil {
                        startSize = settings.iconSize
                        startMouseY = NSEvent.mouseLocation.y
                        model.isResizing = true
                    }
                    // Up makes it bigger; the dock grows a little slower than the mouse moves.
                    let size = (startSize ?? 52) + (NSEvent.mouseLocation.y - startMouseY) * 0.6
                    settings.iconSize = min(max(size, 36), 80).rounded()
                }
                .onEnded { _ in
                    startSize = nil
                    model.isResizing = false
                })
    }
}

/// The red counter an app puts on its icon, like Apple's Dock.
private struct Badge: View {
    let label: String
    let size: CGFloat

    var body: some View {
        Text(label)
            .font(.system(size: max(size * 0.22, 10), weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, size * 0.08)
            .frame(minWidth: size * 0.36, minHeight: size * 0.36)
            .background(Capsule().fill(Color(red: 1, green: 0.23, blue: 0.19)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .fixedSize()
    }
}

/// Dragging an icon reorders the dock live; files from outside open with the app, or go to the trash.
private struct ItemDropDelegate: DropDelegate {
    let item: DockItem?
    let model: DockModel

    func dropEntered(info: DropInfo) {
        if let item { MainActor.assumeIsolated { model.dragEntered(item) } }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let isReorder = MainActor.assumeIsolated { model.draggingPath != nil }
        return DropProposal(operation: isReorder ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        let isReorder = MainActor.assumeIsolated { model.draggingPath != nil }
        if isReorder {
            MainActor.assumeIsolated { model.endDrag() }
            return true
        }
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        let target = item
        let group = DispatchGroup()
        let collected = URLCollector()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                if let url = object as? URL { collected.append(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated { model.drop(collected.urls, on: target) }
        }
        return true
    }
}

private final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [URL] = []
    var urls: [URL] { lock.withLock { list } }
    func append(_ url: URL) { lock.withLock { list.append(url) } }
}

// MARK: - Glass

/// Blur + tint + a light catching the top edge + a gradient rim: reads as a slab of glass.
struct GlassBar: View {
    @ObservedObject var settings: DockSettings
    var cornerRadius: CGFloat? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius ?? settings.cornerRadius, style: .continuous)
        let accent = Color(nsColor: settings.accent)
        ZStack {
            if settings.glass != .none {
                VisualEffect(style: settings.glass).clipShape(shape)
            }
            shape.fill(Color(nsColor: settings.background).opacity(settings.opacity))
            if settings.glass != .none {
                // Light catching the top of the glass.
                shape.fill(LinearGradient(stops: [.init(color: .white.opacity(settings.glass == .clear ? 0.28 : 0.14), location: 0),
                                                  .init(color: .white.opacity(0), location: 0.5)],
                                          startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay {
            if settings.border {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08), accent.opacity(0.55)],
                                                  startPoint: .top, endPoint: .bottom),
                                   lineWidth: 1)
            }
        }
        .overlay {
            shape.inset(by: 1.5).strokeBorder(.white.opacity(0.06), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
    }
}

/// Ends a hover the tracking area misses: the dock stops taking mouse events as soon as the mouse leaves
/// its bar, so "mouse exited" never arrives. While something is hovered, check the mouse 10 times a second.
@MainActor
final class HoverExitWatcher {
    private var timer: Timer?

    func start(_ view: NSView, rect: @escaping () -> NSRect, onExit: @escaping () -> Void) {
        stop()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self, weak view] _ in
            MainActor.assumeIsolated {
                guard let view, let window = view.window,
                      window.convertToScreen(view.convert(rect(), to: nil)).contains(NSEvent.mouseLocation) else {
                    self?.stop()
                    onExit()
                    return
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// Hover for windows that never become active (the dock, the lyrics strip), where SwiftUI's onHover stays
/// silent. An AppKit tracking area reports the mouse; the view itself never takes a click.
struct HoverArea: NSViewRepresentable {
    let onChange: (Bool) -> Void

    final class TrackingView: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private let exitWatcher = HoverExitWatcher()

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            onChange(true)
            exitWatcher.start(self, rect: { [unowned self] in bounds }) { [weak self] in self?.onChange(false) }
        }

        override func mouseExited(with event: NSEvent) {
            exitWatcher.stop()
            onChange(false)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) { view.onChange = onChange }
}

extension View {
    func onTrackedHover(_ action: @escaping (Bool) -> Void) -> some View {
        background(HoverArea(onChange: action))
    }
}

/// A smaller pane of glass inside the dock, for widgets.
struct GlassTile<Content: View>: View {
    let cornerRadius: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(.white.opacity(0.07)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)],
                                                       startPoint: .top, endPoint: .bottom),
                                        lineWidth: 1))
            .clipShape(shape)
    }
}

private struct GlassLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(VisualEffect(style: .smoked).clipShape(Capsule()))
            .background(Capsule().fill(.black.opacity(0.25)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
            .fixedSize()
    }
}

struct VisualEffect: NSViewRepresentable {
    let style: GlassStyle

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        apply(to: view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) { apply(to: view) }

    private func apply(to view: NSVisualEffectView) {
        switch style {
        case .clear:
            view.material = .underWindowBackground
            view.appearance = NSAppearance(named: .vibrantDark)
            view.alphaValue = 0.55
        default:
            view.material = .hudWindow
            view.appearance = NSAppearance(named: .vibrantDark)
            view.alphaValue = 1
        }
    }
}

/// Hops the icon while its app is starting, like Apple's Dock.
private struct Bounce: ViewModifier {
    let active: Bool
    let height: CGFloat
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .offset(y: up ? -height : 0)
            .onChange(of: active, initial: true) { _, isActive in
                if isActive {
                    withAnimation(.easeInOut(duration: 0.3).repeatForever(autoreverses: true)) { up = true }
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { up = false }
                }
            }
    }
}
