import AppKit
import ApplicationServices
import ScreenCaptureKit
import SwiftUI

/// Hovering a running app shows its windows above the icon; clicking one brings that window forward.
/// Thumbnails need Screen Recording, bringing a given window forward needs Accessibility.
@MainActor
final class WindowPreviews: ObservableObject {
    struct Window: Identifiable, Equatable {
        let id: CGWindowID
        let title: String
        let bounds: CGRect
        var image: NSImage?

        /// Cards take the window's shape, so the thumbnail fills them with no empty margins.
        var cardWidth: CGFloat {
            min(max(WindowPreviews.cardHeight * bounds.width / max(bounds.height, 1), 150), 300)
        }
    }

    @Published private(set) var app: DockItem?
    @Published private(set) var windows: [Window] = []
    @Published private(set) var canCapture = CGPreflightScreenCaptureAccess()

    let panel = PreviewPanel()
    private let settings: DockSettings
    private var thumbnails: [CGWindowID: (image: NSImage, date: Date)] = [:]
    private var askedForCapture = false

    nonisolated static let cardHeight: CGFloat = 140
    static let spacing: CGFloat = 12
    static let padding: CGFloat = 14

    init(settings: DockSettings) {
        self.settings = settings
        panel.contentView = FirstMouseHostingView(rootView: PreviewView(previews: self, settings: settings))
    }

    var isVisible: Bool { panel.isVisible }

    /// Shows the windows of `item` above the point `centerX`, with the panel's bottom at `bottom`.
    func show(_ item: DockItem, centerX: CGFloat, bottom: CGFloat, screen: NSScreen) {
        guard let path = item.url?.path,
              let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == path }) else {
            hide()
            return
        }
        let list = Self.windows(of: running.processIdentifier).map { window in
            var window = window
            window.image = thumbnails[window.id]?.image
            return window
        }
        guard !list.isEmpty else {
            hide()
            return
        }
        app = item
        windows = list
        canCapture = CGPreflightScreenCaptureAccess()

        let width = list.reduce(0) { $0 + $1.cardWidth } + CGFloat(list.count - 1) * Self.spacing + Self.padding * 2
        let height = Self.cardHeight + Self.padding * 2 + (canCapture ? 0 : 40)
        let x = min(max(centerX - width / 2, screen.frame.minX + 8), screen.frame.maxX - width - 8)
        panel.setFrame(NSRect(x: x, y: bottom, width: width, height: height), display: true)
        panel.orderFrontRegardless()

        if canCapture {
            capture(list.map(\.id), for: item)
        } else if !askedForCapture {
            askedForCapture = true
            CGRequestScreenCaptureAccess()
        }
    }

    func hide() {
        guard panel.isVisible || app != nil else { return }
        panel.orderOut(nil)
        app = nil
        windows = []
    }

    // MARK: Windows

    /// The app's real windows, including minimised ones and those on other desktops.
    private static func windows(of pid: pid_t) -> [Window] {
        guard let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return info.compactMap { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == pid,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width > 120, bounds.height > 80 else { return nil }
            let title = entry[kCGWindowName as String] as? String ?? ""
            let onScreen = entry[kCGWindowIsOnscreen as String] as? Bool ?? false
            // Untitled off-screen windows are an app's hidden helpers, not something to show.
            guard onScreen || !title.isEmpty else { return nil }
            return Window(id: id, title: title, bounds: bounds)
        }
        .prefix(6)
        .map { $0 }
    }

    private func capture(_ ids: [CGWindowID], for item: DockItem) {
        let fresh = ids.filter { id in thumbnails[id].map { Date().timeIntervalSince($0.date) > 5 } ?? true }
        guard !fresh.isEmpty else { return }
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return }
            for window in content.windows where fresh.contains(window.windowID) {
                let configuration = SCStreamConfiguration()
                let scale = min(300 * 2 / max(window.frame.width, 1), 1)
                configuration.width = Int(window.frame.width * scale)
                configuration.height = Int(window.frame.height * scale)
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: window)
                guard let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                else { continue }
                let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                thumbnails[window.windowID] = (image, Date())
                guard app?.id == item.id, let index = windows.firstIndex(where: { $0.id == window.windowID }) else { continue }
                windows[index].image = image
            }
        }
    }

    // MARK: Bringing a window forward

    func focus(_ window: Window) {
        guard let item = app, let url = item.url,
              let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL == url }) else { return }
        if AXIsProcessTrusted() {
            raise(window, pid: running.processIdentifier)
        } else {
            // Ask once; until then a click still brings the app forward.
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        hide()
    }

    /// Finds the Accessibility window matching the screen window by title and frame, then raises it.
    private func raise(_ window: Window, pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let axWindows = value as? [AXUIElement] else { return }
        let match = axWindows.min { distance($0, to: window) < distance($1, to: window) }
        guard let match else { return }
        AXUIElementSetAttributeValue(match, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(match, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(match, kAXRaiseAction as CFString)
    }

    private func distance(_ element: AXUIElement, to window: Window) -> CGFloat {
        var titleValue: CFTypeRef?, positionValue: CFTypeRef?, sizeValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleValue)
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue)
        var position = CGPoint.zero, size = CGSize.zero
        if let positionValue { AXValueGetValue(positionValue as! AXValue, .cgPoint, &position) }
        if let sizeValue { AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) }
        let titlePenalty: CGFloat = (titleValue as? String) == window.title ? 0 : 10_000
        return titlePenalty + abs(position.x - window.bounds.minX) + abs(position.y - window.bounds.minY)
            + abs(size.width - window.bounds.width) + abs(size.height - window.bounds.height)
    }
}

final class PreviewPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct PreviewView: View {
    @ObservedObject var previews: WindowPreviews
    @ObservedObject var settings: DockSettings

    var body: some View {
        let appIcon = previews.app.flatMap(\.url).map { NSWorkspace.shared.icon(forFile: $0.path) }
        VStack(spacing: 10) {
            HStack(spacing: WindowPreviews.spacing) {
                ForEach(previews.windows) { window in
                    Card(window: window, appIcon: appIcon, accent: Color(nsColor: settings.accent))
                        .onTapGesture { previews.focus(window) }
                }
            }
            if !previews.canCapture {
                Text("Allow Dock911 in System Settings › Privacy & Security › Screen Recording")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
        .padding(WindowPreviews.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassBar(settings: settings, cornerRadius: 20))
        .transition(.opacity)
    }

    /// The window itself fills the card; its title sits on a shade at the bottom, like Mission Control.
    private struct Card: View {
        let window: WindowPreviews.Window
        let appIcon: NSImage?
        let accent: Color
        @State private var hovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            thumbnail
            .frame(width: window.cardWidth, height: WindowPreviews.cardHeight)
            .clipped()
            .overlay(alignment: .bottom) {
                HStack(spacing: 6) {
                    if let appIcon { Image(nsImage: appIcon).resizable().frame(width: 16, height: 16) }
                    Text(window.title.isEmpty ? "Window" : window.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.top, 18)
                .padding(.bottom, 8)
                .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(hovered ? accent : .white.opacity(0.15), lineWidth: hovered ? 2 : 1))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            .scaleEffect(hovered ? 1.04 : 1)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovered)
        }

        @ViewBuilder private var thumbnail: some View {
            if let image = window.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.white.opacity(0.06)
                    if let appIcon { Image(nsImage: appIcon).resizable().frame(width: 44, height: 44).opacity(0.8) }
                }
            }
        }
    }
}
