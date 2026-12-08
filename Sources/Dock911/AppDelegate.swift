import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class DockPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        // No .fullScreenAuxiliary: the dock stays out of full-screen apps, like Apple's.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Auto-hide slides the dock below the screen; AppKit would otherwise push it back on.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets a click on an icon work straight away, without first focusing the panel.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = DockSettings()
    private let nowPlaying = NowPlaying()
    private lazy var lyrics = Lyrics(nowPlaying: nowPlaying)
    private lazy var lyricsWindow = LyricsWindow(lyrics: lyrics, nowPlaying: nowPlaying, settings: settings)
    private let system = SystemStats()
    private let claude = ClaudeUsage()
    private lazy var weather = WeatherService(settings: settings)
    private lazy var model = DockModel(settings: settings, nowPlaying: nowPlaying)
    private lazy var previews = WindowPreviews(settings: settings)
    private lazy var wallpaperColors = WallpaperColors(settings: settings)
    /// Auto-hide: the dock is slid below the screen.
    private var dockHidden = false
    private var leftDockAt: Date?
    /// The active app's window reaches into the dock's area (or is full screen).
    private var windowCoversDock = false
    private var overlapTimer: Timer?
    private var hoverStart: (id: String, date: Date)?
    private var leftPreviewsAt: Date?
    private var lastMouse = NSPoint.zero
    private let panel = DockPanel()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var timer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppleDock.hide()

        model.openSettings = { [weak self] in self?.showSettings() }
        let services = Services(nowPlaying: nowPlaying, lyrics: lyrics, weather: weather, system: system, claude: claude)
        panel.contentView = FirstMouseHostingView(rootView: DockView(model: model, settings: settings, services: services))
        layoutPanel()
        panel.orderFrontRegardless()

        lyricsWindow.defaultOrigin = { [weak self] size in
            guard let self, let screen = self.screen else { return .zero }
            // Centred just above the dock, clear of the icons when they magnify.
            let top = DockLayout.bottomMargin + self.model.barHeight + self.model.iconSize * (self.model.maxScale - 1)
            return NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + top - LyricsView.margin + 12)
        }

        setUpStatusItem()
        trackMouse()
        _ = wallpaperColors
        settings.$preset
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] id in
                if id == Preset.wallpaper.id { DispatchQueue.main.async { self?.wallpaperColors.update(force: true) } }
            }
            .store(in: &cancellables)
        quitCleanlyOnSignals()
        watchWindows()

        settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.layoutPanel() }
            .store(in: &cancellables)
        // A typed city replaces the location; wait for the typing to stop.
        settings.$city
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.weather.refresh() }
            .store(in: &cancellables)
        NotificationCenter.default.addObserver(self, selector: #selector(layoutPanel),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        if !UserDefaults.standard.bool(forKey: "loginItemSetUp") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "loginItemSetUp")
        }
    }

    /// Opening Dock911 again (Spotlight, Finder) while it runs shows its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !replacedByUpdate { AppleDock.restore() }
    }

    /// Set when an update replaces the app: the new copy keeps Apple's Dock hidden, so don't flash it.
    private var replacedByUpdate = false


    private var screen: NSScreen? { NSScreen.screens.first }

    /// The panel spans the bottom of the main screen; only the bar itself takes clicks.
    @objc private func layoutPanel() {
        guard let screen else { return }
        model.availableWidth = screen.frame.width - 24
        let height = ceil(CGFloat(settings.iconSize) * model.maxScale + model.padding * 2 + DockLayout.bottomMargin + DockLayout.labelSpace)
        let y = dockHidden ? screen.frame.minY - height : screen.frame.minY
        panel.setFrame(NSRect(x: screen.frame.minX, y: y, width: screen.frame.width, height: height), display: true)
    }

    // MARK: Mouse

    /// Checks the mouse 60 times a second near the dock, 5 times a second elsewhere, to stay light.
    private func trackMouse(interval: TimeInterval = 1.0 / 5) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func mouseMoved() {
        guard let screen else { return }
        let mouse = NSEvent.mouseLocation
        let near = (mouse.y < panel.frame.maxY + 120 || previews.isVisible) && screen.frame.contains(mouse)
        let interval: TimeInterval = near ? 1.0 / 60 : 1.0 / 5
        if timer?.timeInterval != interval { trackMouse(interval: interval) }
        let mode = settings.hideMode
        if dockHidden {
            let atBottomEdge = mouse.y <= screen.frame.minY + 2 && screen.frame.contains(mouse)
            // Back when the mouse touches the bottom edge, like Apple's, or when nothing covers it anymore.
            if atBottomEdge || mode == .never || (mode == .smart && !windowCoversDock) {
                setDockHidden(false, screen: screen)
            } else {
                return
            }
        }
        var bar = NSRect(x: screen.frame.midX - model.baseBarWidth / 2,
                         y: screen.frame.minY + DockLayout.bottomMargin,
                         width: model.baseBarWidth,
                         height: model.barHeight)
        if model.hoverX != nil {
            // Keep the hover alive over the magnified icons, which grow up and sideways.
            let growth = model.iconSize * (model.maxScale - 1)
            bar = bar.insetBy(dx: -growth * 1.5, dy: 0)
            bar.size.height += growth
        }
        let inside = bar.contains(mouse)
        // While an icon is dragged the dock keeps the mouse, even above the bar, so the drag can end there.
        let interactive = inside || model.isDragging || model.isResizing
        if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
        let hoverX: CGFloat? = inside ? mouse.x - screen.frame.midX : nil
        if hoverX != model.hoverX { model.hoverX = hoverX }
        // SwiftUI has no "drag ended outside" event: a released button ends an icon drag.
        // A quick drag can outrun the gesture's own updates; follow the mouse here too.
        if model.draggingWidget != nil { model.widgetDragMoved() }
        if model.isDragging && NSEvent.pressedMouseButtons == 0 { model.endDrag() }
        if model.isResizing && NSEvent.pressedMouseButtons == 0 { model.isResizing = false }
        updatePreviews(mouse: mouse, screen: screen, overBar: inside)
        if mode == .always || (mode == .smart && windowCoversDock) {
            hideWhenLeft(mouse: mouse, bar: bar, screen: screen)
        } else {
            leftDockAt = nil
        }
    }

    // MARK: Auto-hide

    /// Twice a second: does the active app's window reach into the dock's area?
    private func watchWindows() {
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkWindows() }
        }
        RunLoop.main.add(timer, forMode: .common)
        overlapTimer = timer
    }

    private func checkWindows() {
        guard settings.hideMode == .smart, let screen,
              let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            windowCoversDock = false
            return
        }
        // Window bounds are top-left based; the main screen's height turns the dock's area into that space.
        let height = DockLayout.bottomMargin + model.barHeight
        let zone = CGRect(x: screen.frame.midX - model.baseBarWidth / 2, y: screen.frame.height - height,
                          width: model.baseBarWidth, height: height)
        windowCoversDock = windows.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == front.processIdentifier,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.intersects(zone)
        }
    }

    private func hideWhenLeft(mouse: NSPoint, bar: NSRect, screen: NSScreen) {
        // The strip under the bar counts too: that's where the mouse arrives from the screen edge.
        var keep = bar
        keep.size.height += keep.minY - screen.frame.minY
        keep.origin.y = screen.frame.minY
        let busy = model.isDragging || model.isResizing || previews.isVisible
        if keep.contains(mouse) || busy {
            leftDockAt = nil
        } else if let left = leftDockAt {
            if Date().timeIntervalSince(left) > 0.6 { setDockHidden(true, screen: screen) }
        } else {
            leftDockAt = Date()
        }
    }

    private func setDockHidden(_ hidden: Bool, screen: NSScreen) {
        guard hidden != dockHidden else { return }
        dockHidden = hidden
        leftDockAt = nil
        if hidden {
            hidePreviews()
            model.hoverX = nil
            panel.ignoresMouseEvents = true
        }
        var frame = panel.frame
        frame.origin.y = hidden ? screen.frame.minY - frame.height : screen.frame.minY
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    // MARK: Window previews

    /// Previews open after a short hover on a running app, follow the mouse to other apps,
    /// and stay open while the mouse travels up to them.
    private func updatePreviews(mouse: NSPoint, screen: NSScreen, overBar: Bool) {
        guard settings.showPreviews, !model.isDragging, !model.isResizing else { return hidePreviews() }
        // Passing over the dock isn't asking for previews: the mouse has to rest on an icon.
        let moving = hypot(mouse.x - lastMouse.x, mouse.y - lastMouse.y) > 2
        lastMouse = mouse
        let index = overBar ? model.hoveredIndex() : nil
        if let index, model.items[index].kind == .app,
           let path = model.items[index].url?.path, model.runningPaths.contains(path) {
            let item = model.items[index]
            leftPreviewsAt = nil
            if previews.isVisible {
                if previews.app?.id != item.id { showPreviews(item, index: index, screen: screen) }
            } else if hoverStart?.id != item.id || moving {
                hoverStart = (item.id, Date())
            } else if let start = hoverStart, Date().timeIntervalSince(start.date) > 0.5 {
                showPreviews(item, index: index, screen: screen)
            }
            return
        }
        hoverStart = nil
        guard previews.isVisible else { return }
        let frame = previews.panel.frame
        let corridor = NSRect(x: frame.minX, y: screen.frame.minY, width: frame.width, height: frame.minY - screen.frame.minY)
        if frame.insetBy(dx: -8, dy: -8).contains(mouse) || corridor.contains(mouse) {
            leftPreviewsAt = nil
        } else if let left = leftPreviewsAt {
            if Date().timeIntervalSince(left) > 0.25 { hidePreviews() }
        } else {
            leftPreviewsAt = Date()
        }
    }

    private func showPreviews(_ item: DockItem, index: Int, screen: NSScreen) {
        let bottom = screen.frame.minY + DockLayout.bottomMargin + model.barHeight + model.iconSize * (model.maxScale - 1) + 10
        previews.show(item, centerX: screen.frame.midX + model.centerOffset(of: index), bottom: bottom, screen: screen)
        model.previewedID = previews.isVisible ? item.id : nil
    }

    private func hidePreviews() {
        previews.hide()
        hoverStart = nil
        leftPreviewsAt = nil
        if model.previewedID != nil { model.previewedID = nil }
    }

    // MARK: Menu bar and settings

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Dock911")
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Dock Settings…", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit and Restore Apple's Dock", action: #selector(quit), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            // The hosting controller sizes the window to the form; a bare hosting view left it zero-sized.
            let controller = NSHostingController(rootView: SettingsView(settings: settings, lyrics: lyrics) { [weak self] in self?.quit() })
            controller.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.title = "Dock Settings"
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// `pkill` or a logout still puts Apple's Dock back; SIGUSR1 (sent by build.sh before an update) doesn't.
    private func quitCleanlyOnSignals() {
        signal(SIGUSR1, SIG_IGN)
        let update = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        update.setEventHandler { [weak self] in
            self?.replacedByUpdate = true
            NSApp.terminate(nil)
        }
        update.resume()
        signalSources.append(update)
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }
}
