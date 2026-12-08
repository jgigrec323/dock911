import AppKit
import Combine
import SwiftUI

/// Lyrics for the song playing, from LRCLIB (lrclib.net): free, open, no account or key.
/// Only the song's title, artist, album and length are sent, and only while the lyrics are open.
@MainActor
final class Lyrics: ObservableObject {
    struct Line: Equatable {
        let time: Double
        let text: String
    }

    enum State: Equatable {
        case idle, loading, missing, instrumental
        case synced([Line])
        case plain(String)
    }

    @Published private(set) var state: State = .idle
    @Published var isOpen: Bool {
        didSet {
            UserDefaults.standard.set(isOpen, forKey: "lyricsOpen")
            refresh()
        }
    }

    /// The strip's look: text size (1 = normal) and glass width, set from the strip itself or the settings.
    static let textScaleRange: ClosedRange<Double> = 0.7...1.5
    static let widthRange: ClosedRange<Double> = 420...1200
    static let defaultWidth: Double = 680
    @Published var textScale: Double { didSet { UserDefaults.standard.set(textScale, forKey: "lyricsTextScale") } }
    @Published var width: Double { didSet { UserDefaults.standard.set(width, forKey: "lyricsWidth") } }

    func resetSize() {
        textScale = 1
        width = Self.defaultWidth
    }

    let nowPlaying: NowPlaying
    private var cache: [String: State] = [:]
    private var loadingID: String?
    private var syncTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    init(nowPlaying: NowPlaying) {
        self.nowPlaying = nowPlaying
        isOpen = UserDefaults.standard.bool(forKey: "lyricsOpen")
        textScale = UserDefaults.standard.object(forKey: "lyricsTextScale") as? Double ?? 1
        width = UserDefaults.standard.object(forKey: "lyricsWidth") as? Double ?? Self.defaultWidth
        nowPlaying.$track.removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
            .store(in: &cancellables)
        nowPlaying.$isPlaying.removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
            .store(in: &cancellables)
    }

    private func refresh() {
        guard isOpen, let track = nowPlaying.track else {
            stopSyncing()
            return
        }
        // A seek in the app isn't announced: while the lyrics show, ask where the song is every few seconds.
        if nowPlaying.isPlaying {
            startSyncing()
        } else {
            stopSyncing()
        }
        let key = Self.key(track)
        if let cached = cache[key] {
            state = cached
            return
        }
        guard loadingID != key else { return }
        loadingID = key
        state = .loading
        Task {
            let result = await Self.fetch(track)
            if result != .missing { cache[key] = result }
            guard loadingID == key else { return }
            loadingID = nil
            if let current = nowPlaying.track, Self.key(current) == key { state = result }
        }
    }

    private func startSyncing() {
        guard syncTimer == nil else { return }
        nowPlaying.syncPosition()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.nowPlaying.syncPosition() }
        }
        RunLoop.main.add(timer, forMode: .common)
        syncTimer = timer
    }

    private func stopSyncing() {
        syncTimer?.invalidate()
        syncTimer = nil
    }

    private static func key(_ track: NowPlaying.Track) -> String { "\(track.player.rawValue)|\(track.id)" }

    // MARK: LRCLIB

    private struct Record: Decodable {
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// The exact song first, then without "(feat. …)" or "- Remastered", then a search close to its length.
    private static func fetch(_ track: NowPlaying.Track) async -> State {
        let title = cleanTitle(track.name)
        var attempts: [[String: String]] = [
            ["track_name": track.name, "artist_name": track.artist, "album_name": track.album],
        ]
        if title != track.name { attempts.append(["track_name": title, "artist_name": track.artist]) }
        for attempt in attempts {
            var query = attempt
            if track.duration > 0 { query["duration"] = String(Int(track.duration.rounded())) }
            if let record: Record = await get("get", query), let state = state(from: record) { return state }
        }
        guard let records: [Record] = await get("search", ["track_name": title, "artist_name": track.artist]) else {
            return .missing
        }
        let close = records.filter { record in
            guard track.duration > 0, let duration = record.duration else { return true }
            return abs(duration - track.duration) < 4
        }
        let best = close.first { $0.syncedLyrics?.isEmpty == false } ?? close.first
        return best.flatMap(state(from:)) ?? .missing
    }

    private static func state(from record: Record) -> State? {
        if record.instrumental == true { return .instrumental }
        if let synced = record.syncedLyrics, !synced.isEmpty {
            let lines = parse(synced)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = record.plainLyrics, !plain.isEmpty { return .plain(plain) }
        return nil
    }

    private static func get<T: Decodable>(_ path: String, _ query: [String: String]) async -> T? {
        var components = URLComponents(string: "https://lrclib.net/api/\(path)")!
        components.queryItems = query.filter { !$0.value.isEmpty }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        // LRCLIB asks apps to say who they are.
        request.setValue("Dock911 (https://github.com/jgigrec323/dock911)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// "Song (feat. X) - Remastered 2011" → "Song".
    static func cleanTitle(_ title: String) -> String {
        var text = title
        text = text.replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*(feat|ft\.|with|remaster|version|edit|live|mono|stereo|mix)[^\)\]]*[\)\]]"#,
                                         with: "", options: [.regularExpression, .caseInsensitive])
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? title : text
    }

    /// LRC: "[01:02.50] words", sometimes several times on one line for a repeated chorus.
    static func parse(_ lrc: String) -> [Line] {
        let stamp = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:[.,]\d+)?)\]"#)
        var lines: [Line] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let range = NSRange(raw.startIndex..., in: raw)
            let matches = stamp.matches(in: raw, range: range)
            guard let last = matches.last, let end = Range(last.range, in: raw) else { continue }
            let text = raw[end.upperBound...].trimmingCharacters(in: .whitespaces)
            for match in matches {
                guard let minutes = Range(match.range(at: 1), in: raw).flatMap({ Double(raw[$0]) }),
                      let seconds = Range(match.range(at: 2), in: raw)
                        .flatMap({ Double(raw[$0].replacingOccurrences(of: ",", with: ".")) }) else { continue }
                lines.append(Line(time: minutes * 60 + seconds, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}

// MARK: - The floating strip

final class LyricsPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(origin: .zero, size: LyricsView.windowSize(width: Lyrics.defaultWidth, textScale: 1)),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        // Over full-screen apps too: singing along while working is the point.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the strip while the lyrics are open and a song is loaded, and remembers where it was dragged.
@MainActor
final class LyricsWindow {
    private let panel = LyricsPanel()
    private let lyrics: Lyrics
    private let nowPlaying: NowPlaying
    /// Where the strip sits until it is dragged: just above the dock.
    var defaultOrigin: (NSSize) -> NSPoint = { _ in .zero }
    private var cancellables: Set<AnyCancellable> = []
    private var placing = false

    init(lyrics: Lyrics, nowPlaying: NowPlaying, settings: DockSettings) {
        self.lyrics = lyrics
        self.nowPlaying = nowPlaying
        panel.contentView = FirstMouseHostingView(rootView: LyricsView(lyrics: lyrics, nowPlaying: nowPlaying, settings: settings,
                                                                        window: { [weak panel] in panel }))
        lyrics.$isOpen.combineLatest(nowPlaying.$track.map { $0 != nil })
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] visible in DispatchQueue.main.async { self?.setVisible(visible) } }
            .store(in: &cancellables)
        // A new width or text size resizes the window around the strip's centre, keeping its bottom in place.
        lyrics.$width.combineLatest(lyrics.$textScale)
            .sink { [weak self] width, scale in self?.resize(to: LyricsView.windowSize(width: width, textScale: scale)) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel)
            .sink { [weak self] _ in
                guard let self, !self.placing else { return }
                self.saveOrigin()
            }
            .store(in: &cancellables)
    }

    private func setVisible(_ visible: Bool) {
        guard visible else {
            panel.orderOut(nil)
            return
        }
        placing = true
        panel.setFrameOrigin(savedOrigin ?? defaultOrigin(panel.frame.size))
        placing = false
        panel.orderFrontRegardless()
    }

    private func resize(to size: NSSize) {
        let frame = panel.frame
        guard frame.size != size else { return }
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY, width: size.width, height: size.height),
                       display: true)
        // Only once it is on screen, and only if it was placed by hand: an unplaced strip keeps following the dock.
        if panel.isVisible && UserDefaults.standard.string(forKey: "lyricsOrigin") != nil { saveOrigin() }
    }

    private func saveOrigin() {
        UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "lyricsOrigin")
    }

    /// The dragged position, if it is still on a connected screen.
    private var savedOrigin: NSPoint? {
        guard let text = UserDefaults.standard.string(forKey: "lyricsOrigin") else { return nil }
        let origin = NSPointFromString(text)
        let frame = NSRect(origin: origin, size: panel.frame.size)
        return NSScreen.screens.contains { $0.visibleFrame.intersects(frame) } ? origin : nil
    }
}

struct LyricsView: View {
    /// Room around the glass for its shadow to fade out; a smaller window cut it off into a visible box.
    static let margin: CGFloat = 40
    /// The glass grows taller with long lines; the window leaves room for the tallest at that text size.
    static func windowSize(width: Double, textScale: Double) -> NSSize {
        NSSize(width: width + margin * 2, height: 200 * textScale + margin * 2)
    }
    /// Lines show a moment early, so there's time to read before singing.
    private static let lead = 0.35

    @ObservedObject var lyrics: Lyrics
    @ObservedObject var nowPlaying: NowPlaying
    @ObservedObject var settings: DockSettings
    let window: () -> NSWindow?
    @State private var closeHovered = false
    @State private var stripHovered = false
    @State private var dragStart: (mouse: NSPoint, origin: NSPoint)?
    @State private var resizeStart: (mouse: CGFloat, width: Double)?

    private var scale: CGFloat { lyrics.textScale }

    var body: some View {
        let size = Self.windowSize(width: lyrics.width, textScale: lyrics.textScale)
        // The glass sits at the bottom of the window and grows upwards; the clear space above lets clicks through.
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack(alignment: .topTrailing) {
                content
                    .padding(.horizontal, 44)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, minHeight: 118 * scale)
                closeButton
            }
            .overlay(alignment: .leading) { edgeHandle(.leading) }
            .overlay(alignment: .trailing) { edgeHandle(.trailing) }
            .frame(width: lyrics.width)
            .background(GlassBar(settings: settings, cornerRadius: 22))
            .contentShape(RoundedRectangle(cornerRadius: 22))
            .onTrackedHover { inside in withAnimation(.easeOut(duration: 0.15)) { stripHovered = inside } }
            .gesture(drag)
            .contextMenu {
                Button("Make Text Bigger") { lyrics.textScale = min(lyrics.textScale + 0.1, Lyrics.textScaleRange.upperBound) }
                    .disabled(lyrics.textScale >= Lyrics.textScaleRange.upperBound - 0.01)
                Button("Make Text Smaller") { lyrics.textScale = max(lyrics.textScale - 0.1, Lyrics.textScaleRange.lowerBound) }
                    .disabled(lyrics.textScale <= Lyrics.textScaleRange.lowerBound + 0.01)
                Divider()
                Button("Reset Size") { lyrics.resetSize() }
                Button("Close Lyrics") { lyrics.isOpen = false }
            }
            .foregroundStyle(.white)
        }
        .padding(Self.margin)
        .frame(width: size.width, height: size.height)
    }

    /// A grip on each side, shown while the mouse is on the strip: drag it to make the strip wider or narrower.
    /// The strip stays centred, so both sides move and the grip stays under the mouse.
    private func edgeHandle(_ edge: HorizontalEdge) -> some View {
        Capsule()
            .fill(.white.opacity(stripHovered || resizeStart != nil ? 0.45 : 0))
            .frame(width: 4, height: 30)
            .frame(width: 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTrackedHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { _ in
                    let mouse = NSEvent.mouseLocation.x
                    let start = resizeStart ?? (mouse, lyrics.width)
                    resizeStart = start
                    let delta = Double(mouse - start.mouse) * (edge == .trailing ? 2 : -2)
                    let width = min(max(start.width + delta, Lyrics.widthRange.lowerBound), Lyrics.widthRange.upperBound)
                    lyrics.width = width.rounded()
                }
                .onEnded { _ in resizeStart = nil })
            .padding(.horizontal, 2)
    }

    @ViewBuilder private var content: some View {
        switch lyrics.state {
        case .synced(let lines):
            TimelineView(.animation(minimumInterval: 0.1, paused: !nowPlaying.isPlaying)) { context in
                let index = currentIndex(lines, at: nowPlaying.position(at: context.date) + Self.lead)
                SyncedLines(lines: lines, index: index, scale: scale)
            }
        case .plain(let text):
            ScrollView {
                Text(text)
                    .font(.system(size: 15 * scale, weight: .medium))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            .frame(height: 150 * scale)
        case .loading, .idle:
            ProgressView().controlSize(.small).tint(.white)
        case .instrumental:
            Message(symbol: "music.note", text: "Instrumental", scale: scale)
        case .missing:
            Message(symbol: "text.badge.xmark", text: "No lyrics for this song", scale: scale)
        }
    }

    /// The last line whose time has come; -1 before the first one.
    private func currentIndex(_ lines: [Line], at time: Double) -> Int {
        var low = 0, high = lines.count - 1, found = -1
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }

    typealias Line = Lyrics.Line

    /// Drag the strip anywhere. The mouse's screen position is used, as the window moves under the gesture.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { _ in
                guard let window = window() else { return }
                let mouse = NSEvent.mouseLocation
                let start = dragStart ?? (mouse, window.frame.origin)
                dragStart = start
                window.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                              y: start.origin.y + mouse.y - start.mouse.y))
            }
            .onEnded { _ in
                dragStart = nil
                if let window = window() {
                    UserDefaults.standard.set(NSStringFromPoint(window.frame.origin), forKey: "lyricsOrigin")
                }
            }
    }

    private var closeButton: some View {
        Image(systemName: "xmark")
            .font(.system(size: 11, weight: .bold))
            .frame(width: 24, height: 24)
            .background(Circle().fill(.white.opacity(closeHovered ? 0.22 : 0.1)))
            .opacity(closeHovered ? 1 : 0.6)
            .contentShape(Circle())
            .onTrackedHover { inside in withAnimation(.easeOut(duration: 0.12)) { closeHovered = inside } }
            .onTapGesture { lyrics.isOpen = false }
            .help("Close lyrics")
            .padding(10)
    }

    private struct Message: View {
        let symbol: String
        let text: String
        let scale: CGFloat

        var body: some View {
            Label(text, systemImage: symbol)
                .font(.system(size: 15 * scale, weight: .medium))
                .opacity(0.6)
        }
    }

    /// The line before (faded), the line to sing (bright), the line after (faded). Each line keeps its
    /// identity, so a new line slides up into place instead of the text swapping.
    private struct SyncedLines: View {
        let lines: [Line]
        let index: Int
        let scale: CGFloat

        var body: some View {
            VStack(spacing: 8 * scale) {
                ForEach((index - 1)...(index + 1), id: \.self) { position in
                    let isCurrent = position == index
                    Text(text(at: position))
                        .font(.system(size: (isCurrent ? 24 : 15) * scale, weight: isCurrent ? .bold : .medium))
                        .opacity(isCurrent ? 1 : 0.4)
                        // Long lines wrap instead of ending in "…"; the glass grows to fit.
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .shadow(color: .black.opacity(isCurrent ? 0.35 : 0), radius: 4, y: 1)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                removal: .move(edge: .top).combined(with: .opacity)))
                }
            }
            .multilineTextAlignment(.center)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: index)
        }

        /// Before the first line: a note. A blank line in the lyrics is a musical break.
        private func text(at position: Int) -> String {
            guard position >= 0, position < lines.count else { return position == -1 ? "♪" : " " }
            return lines[position].text.isEmpty ? "♪" : lines[position].text
        }
    }
}
