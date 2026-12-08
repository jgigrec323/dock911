import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum Widget: String, CaseIterable {
    case weather, system, claude, music

    var title: String {
        switch self {
        case .weather: return "Weather"
        case .system: return "Battery, CPU and Memory"
        case .claude: return "Claude Code Usage"
        case .music: return "Music Player"
        }
    }

    /// Width at the default 52 pt icon size; widgets scale with the icons.
    var baseWidth: CGFloat {
        switch self {
        case .weather: return 128
        case .system: return 156
        case .claude: return 196
        case .music: return 312
        }
    }
}

struct DockItem: Identifiable, Equatable {
    enum Kind: Equatable { case app, separator, trash, widget(Widget) }

    let id: String
    let kind: Kind
    let url: URL?
    let name: String
    let isPinned: Bool
    var bundleID: String? = nil
}

enum DockLayout {
    static let bottomMargin: CGFloat = 6
    static let separatorWidth: CGFloat = 14
    static let labelSpace: CGFloat = 48
}

/// The apps shown in the dock, which are running, and the hover magnification maths.
@MainActor
final class DockModel: ObservableObject {
    static let finderPath = "/System/Library/CoreServices/Finder.app"

    @Published private(set) var items: [DockItem] = []
    @Published private(set) var runningPaths: Set<String> = []
    @Published private(set) var launching: Set<String> = []
    @Published private(set) var trashFull = false
    @Published private(set) var iconVersion = 0
    /// Mouse x relative to the screen's centre while it is over the dock, nil otherwise.
    @Published var hoverX: CGFloat?
    /// The app whose windows are previewed; its name label stays hidden meanwhile.
    @Published var previewedID: String?
    /// The app icon being dragged inside the dock.
    @Published private(set) var draggingPath: String?
    /// The widget being dragged inside the dock.
    @Published private(set) var draggingWidget: Widget?
    var isDragging: Bool { draggingPath != nil || draggingWidget != nil }
    /// A separator is being dragged up or down to resize the dock.
    @Published var isResizing = false

    let badges = BadgeWatcher()

    var openSettings: () -> Void = {}

    let settings: DockSettings
    let nowPlaying: NowPlaying
    private var cancellables: Set<AnyCancellable> = []
    private let defaults = UserDefaults.standard
    private var pinned: [String] { didSet { defaults.set(pinned, forKey: "pinned") } }
    private var iconCache: [String: NSImage] = [:]

    init(settings: DockSettings, nowPlaying: NowPlaying) {
        self.settings = settings
        self.nowPlaying = nowPlaying
        // First launch starts from the apps already in Apple's Dock.
        pinned = defaults.stringArray(forKey: "pinned") ?? AppleDock.pinnedApps()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appLaunched), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appTerminated), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        nowPlaying.$track.map { $0 != nil }.removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.rebuild() } }
            .store(in: &cancellables)
        settings.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.settingsChanged() } }
            .store(in: &cancellables)
        rebuild()
    }

    // MARK: Items

    func rebuild() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid()
        }
        let runningList = running.compactMap { $0.bundleURL?.path }
        let fm = FileManager.default

        // Widgets on either side of the apps, in the order the person chose; the trash last.
        var list: [DockItem] = []
        list += visibleWidgets(left: true).map(widgetItem)
        if !list.isEmpty { list.append(separator("separator-widgets")) }

        list.append(appItem(Self.finderPath, pinned: true))
        for path in pinned where path != Self.finderPath && fm.fileExists(atPath: path) {
            list.append(appItem(path, pinned: true))
        }

        // Open apps that are not kept follow the kept ones in the same row; the glow says they are open.
        let pinnedSet = Set(pinned + [Self.finderPath])
        var extras: [String] = []
        for path in runningList where !pinnedSet.contains(path) && !extras.contains(path) {
            extras.append(path)
        }
        list += extras.map { appItem($0, pinned: false) }
        list.append(separator("separator-trash"))
        list += visibleWidgets(left: false).map(widgetItem)
        list.append(DockItem(id: "trash", kind: .trash, url: trashURL, name: "Trash", isPinned: true))

        let trashItems = (try? fm.contentsOfDirectory(atPath: trashURL.path)) ?? []
        let full = trashItems.contains { $0 != ".DS_Store" }
        if full != trashFull { trashFull = full; refreshIcons() }
        let runningSet = Set(runningList)
        if runningSet != runningPaths { runningPaths = runningSet }
        if list != items { items = list }
        fitIconSize()
    }

    /// The music player only shows while a song is loaded.
    private func visibleWidgets(left: Bool) -> [Widget] {
        settings.widgets(left: left).filter { settings.isShown($0) && ($0 != .music || nowPlaying.track != nil) }
    }

    private var trashURL: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash") }

    private func separator(_ id: String) -> DockItem {
        DockItem(id: id, kind: .separator, url: nil, name: "", isPinned: false)
    }

    private func widgetItem(_ widget: Widget) -> DockItem {
        DockItem(id: "widget-\(widget.rawValue)", kind: .widget(widget), url: nil, name: "", isPinned: false)
    }

    private func appItem(_ path: String, pinned: Bool) -> DockItem {
        DockItem(id: path, kind: .app, url: URL(fileURLWithPath: path),
                 name: FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""),
                 isPinned: pinned,
                 bundleID: bundleIDs[path] ?? cacheBundleID(path))
    }

    @objc private func appLaunched(_ note: Notification) {
        if let path = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL?.path {
            launching.remove(path)
        }
        rebuild()
    }

    @objc private func appTerminated(_ note: Notification) { rebuild() }

    private var bundleIDs: [String: String] = [:]

    private func cacheBundleID(_ path: String) -> String? {
        let id = Bundle(url: URL(fileURLWithPath: path))?.bundleIdentifier
        bundleIDs[path] = id
        return id
    }

    /// The themed icons depend on the style and the accent colour.
    private var iconStyleKey = ""

    private func settingsChanged() {
        let key = "\(settings.iconStyle.rawValue)|\(settings.accentHex)"
        if key != iconStyleKey {
            iconStyleKey = key
            refreshIcons()
        }
        rebuild()
    }

    @objc private func appActivated(_ note: Notification) { rebuild() }

    // MARK: Actions

    func open(_ item: DockItem) {
        guard let url = item.url else { return }
        if item.kind == .trash {
            NSWorkspace.shared.open(url)
            return
        }
        if !runningPaths.contains(url.path) {
            launching.insert(url.path)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.launching.remove(url.path) }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }

    func quit(_ item: DockItem) {
        NSWorkspace.shared.runningApplications
            .filter { $0.bundleURL == item.url }
            .forEach { $0.terminate() }
    }

    func setPinned(_ item: DockItem, _ keep: Bool) {
        guard let path = item.url?.path, path != Self.finderPath else { return }
        if keep {
            if !pinned.contains(path) { pinned.append(path) }
        } else {
            pinned.removeAll { $0 == path }
        }
        rebuild()
    }

    func move(_ item: DockItem, by offset: Int) {
        guard let path = item.url?.path, let index = pinned.firstIndex(of: path) else { return }
        let target = index + offset
        guard pinned.indices.contains(target) else { return }
        pinned.swapAt(index, target)
        rebuild()
    }

    func canMove(_ item: DockItem, by offset: Int) -> Bool {
        guard let path = item.url?.path, let index = pinned.firstIndex(of: path) else { return false }
        return pinned.indices.contains(index + offset)
    }

    // MARK: Drag and drop

    func beginDrag(_ item: DockItem) {
        guard item.kind == .app, let path = item.url?.path, path != Self.finderPath else { return }
        draggingPath = path
    }

    func endDrag() {
        if draggingPath != nil { draggingPath = nil }
        if draggingWidget != nil { draggingWidget = nil }
    }

    func beginDrag(_ widget: Widget) { draggingWidget = widget }

    /// Live reordering of a widget: it swaps with the widget under the mouse, and past the middle of the apps
    /// it moves to the other side.
    func widgetDragMoved() {
        guard let dragged = draggingWidget, let screen = NSScreen.screens.first,
              let from = items.firstIndex(where: { $0.kind == .widget(dragged) }) else { return }
        let x = NSEvent.mouseLocation.x - screen.frame.midX
        let centers = baseCenters
        guard let index = items.indices.first(where: { abs(centers[$0] - x) <= baseWidth(items[$0]) / 2 + spacing / 2 }),
              index != from else { return }
        switch items[index].kind {
        case .widget(let other):
            // Widgets differ in width: only swap once the mouse would land on the dragged widget afterwards,
            // or the two would swap back and forth.
            let movingRight = index > from
            let width = baseWidth(items[from])
            let start = centers[index] - baseWidth(items[index]) / 2
            let end = start + baseWidth(items[index])
            if movingRight ? x < end - width : x > start + width { return }
            settings.moveWidget(dragged, nextTo: other, after: movingRight)
        case .app, .separator:
            let apps = items.indices.filter { items[$0].kind == .app }
            guard let first = apps.first, let last = apps.last else { return }
            let middle = (centers[first] + centers[last]) / 2
            let onLeft = settings.isOnLeft(dragged)
            if onLeft && x > middle {
                settings.moveWidget(dragged, toLeft: false)
            } else if !onLeft && x < middle {
                settings.moveWidget(dragged, toLeft: true)
            }
        case .trash:
            return
        }
    }

    /// The dragged icon takes the place of the one under the mouse.
    func dragMoved() {
        guard draggingPath != nil, let index = hoveredIndex() else { return }
        dragEntered(items[index])
    }

    /// Live reordering: the dragged app takes the place of the one under the mouse, and is kept in the dock.
    func dragEntered(_ target: DockItem) {
        guard let dragged = draggingPath, let targetPath = target.url?.path, dragged != targetPath,
              target.kind == .app, target.isPinned || targetPath == Self.finderPath else { return }
        var list = pinned
        let from = list.firstIndex(of: dragged)
        if let from { list.remove(at: from) }
        let index: Int
        if targetPath == Self.finderPath {
            index = 0
        } else if let target = list.firstIndex(of: targetPath) {
            // Moving right lands after the target, moving left lands before it.
            index = from.map { $0 <= target ? target + 1 : target } ?? target
        } else {
            return
        }
        list.insert(dragged, at: index)
        pinned = list
        rebuild()
    }

    /// Files dropped from outside: apps join the dock next to the target, other files open with the target app.
    func drop(_ urls: [URL], on target: DockItem?) {
        let apps = urls.filter { $0.pathExtension == "app" }
        if !apps.isEmpty {
            var list = pinned.filter { path in !apps.contains { $0.path == path } }
            let index = target?.url.flatMap { list.firstIndex(of: $0.path) }.map { $0 + 1 } ?? list.count
            list.insert(contentsOf: apps.map(\.path), at: min(index, list.count))
            pinned = list
            rebuild()
            return
        }
        guard let target, let appURL = target.url, !urls.isEmpty else { return }
        if target.kind == .trash {
            NSWorkspace.shared.recycle(urls)
        } else {
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Centre of an item relative to the screen's centre, before magnification.
    func centerOffset(of index: Int) -> CGFloat {
        let centers = baseCenters
        return centers.indices.contains(index) ? centers[index] : 0
    }

    func revealInFinder(_ item: DockItem) {
        guard let url = item.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Icons

    private var iconsFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Dock911/Icons", isDirectory: true)
    }

    private func customIconURL(for item: DockItem) -> URL? {
        guard let url = item.url else { return nil }
        let key = Bundle(url: url)?.bundleIdentifier ?? url.deletingPathExtension().lastPathComponent
        return iconsFolder.appendingPathComponent("\(key).png")
    }

    func hasCustomIcon(_ item: DockItem) -> Bool {
        guard let url = customIconURL(for: item) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func icon(for item: DockItem) -> NSImage {
        if let cached = iconCache[item.id] { return cached }
        var image: NSImage
        if item.kind == .trash {
            image = NSImage(named: trashFull ? NSImage.trashFullName : NSImage.trashEmptyName) ?? NSImage()
        } else if let custom = customIconURL(for: item), let loaded = NSImage(contentsOf: custom) {
            image = loaded
        } else if let url = item.url {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage()
        }
        if settings.iconStyle == .framed {
            image = IconTheme.framed(image, accent: Color(nsColor: settings.accent))
        }
        iconCache[item.id] = image
        return image
    }

    func chooseIcon(for item: DockItem) {
        guard let destination = customIconURL(for: item) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose an image for \(item.name) (.png or .icns). macosicons.com has plenty."
        panel.prompt = "Use This Icon"
        guard panel.runModal() == .OK, let source = panel.url, let image = NSImage(contentsOf: source),
              let png = image.pngData(size: 512) else { return }
        try? FileManager.default.createDirectory(at: iconsFolder, withIntermediateDirectories: true)
        try? png.write(to: destination)
        refreshIcons()
    }

    func resetIcon(for item: DockItem) {
        guard let url = customIconURL(for: item) else { return }
        try? FileManager.default.removeItem(at: url)
        refreshIcons()
    }

    private func refreshIcons() {
        iconCache.removeAll()
        iconVersion += 1
    }

    // MARK: Layout

    /// The chosen icon size, shrunk when the dock would not fit on the screen.
    @Published private(set) var iconSize: CGFloat = 52
    /// Screen width minus a margin, set by the app delegate.
    var availableWidth: CGFloat = .greatestFiniteMagnitude {
        didSet { if availableWidth != oldValue { fitIconSize() } }
    }

    private func fitIconSize() {
        let wanted = CGFloat(settings.iconSize)
        let separators = CGFloat(items.filter { $0.kind == .separator }.count) * DockLayout.separatorWidth
        // Everything but the separators grows with the icon size: icons, widgets, spacing, padding.
        let scaled = items.reduce(0) { total, item in
            switch item.kind {
            case .separator: return total
            case .widget(let widget): return total + widget.baseWidth / 52
            case .app, .trash: return total + 1
            }
        } + settings.iconSpacing * CGFloat(max(items.count - 1, 0)) + 0.18 * 2
        let fitting = ((availableWidth - separators) / scaled).rounded(.down)
        let size = max(min(wanted, fitting), 28)
        if size != iconSize { iconSize = size }
    }
    var spacing: CGFloat { (iconSize * settings.iconSpacing).rounded() }
    var padding: CGFloat { (iconSize * 0.18).rounded() }
    var barHeight: CGFloat { iconSize + padding * 2 }
    var maxScale: CGFloat { settings.magnify ? settings.magnifyScale : 1 }

    /// Widgets are drawn for 52 pt icons and scale with them.
    var unit: CGFloat { iconSize / 52 }

    func baseWidth(_ item: DockItem) -> CGFloat {
        switch item.kind {
        case .separator: return DockLayout.separatorWidth
        case .widget(let widget): return widget.baseWidth * unit
        case .app, .trash: return iconSize
        }
    }

    private func magnifies(_ item: DockItem) -> Bool { item.kind == .app || item.kind == .trash }

    /// Width of the bar with no magnification; it is centred on the screen.
    var baseBarWidth: CGFloat {
        items.reduce(0) { $0 + baseWidth($1) } + spacing * CGFloat(max(items.count - 1, 0)) + padding * 2
    }

    /// Centre of each item relative to the bar's centre, before magnification.
    private var baseCenters: [CGFloat] {
        var x = -baseBarWidth / 2 + padding
        return items.map { item in
            let width = baseWidth(item)
            defer { x += width + spacing }
            return x + width / 2
        }
    }

    func scales() -> [CGFloat] {
        let centers = baseCenters
        return items.indices.map { index in
            guard settings.magnify, let hoverX, magnifies(items[index]) else { return 1 }
            let distance = abs(hoverX - centers[index])
            let reach = iconSize * 2.6
            guard distance < reach else { return 1 }
            let t = (cos(distance / reach * .pi) + 1) / 2
            return 1 + (maxScale - 1) * t
        }
    }

    func hoveredIndex() -> Int? {
        guard let hoverX else { return nil }
        let centers = baseCenters
        return items.indices
            .filter { magnifies(items[$0]) }
            .min { abs(centers[$0] - hoverX) < abs(centers[$1] - hoverX) }
            .flatMap { abs(centers[$0] - hoverX) <= iconSize / 2 + spacing ? $0 : nil }
    }
}

extension NSImage {
    /// Renders the image at a fixed size so an .icns keeps its sharpest version.
    func pngData(size: CGFloat) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
