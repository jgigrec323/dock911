import AppKit
import CoreImage
import os

private let log = Logger(subsystem: "local.jean.dock911", category: "now-playing")

/// The music apps the player widget follows.
enum Player: String, CaseIterable {
    case spotify, music

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        }
    }

    /// The name AppleScript knows the app by.
    var scriptName: String {
        switch self {
        case .spotify: return "Spotify"
        case .music: return "Music"
        }
    }

    /// Both apps announce every change themselves, so reading what plays needs no permission.
    var notification: NSNotification.Name {
        switch self {
        case .spotify: return NSNotification.Name("com.spotify.client.PlaybackStateChanged")
        case .music: return NSNotification.Name("com.apple.Music.playerInfo")
        }
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}

/// What Spotify or Apple Music is playing. When both are open, the one that played last wins.
/// Only the buttons (and the lyrics' clock) go through AppleScript, which macOS asks about once per app.
@MainActor
final class NowPlaying: ObservableObject {
    struct Track: Equatable {
        let id: String
        let name: String
        let artist: String
        let album: String
        let duration: Double
        let player: Player
    }

    private struct Snapshot {
        var track: Track
        var playing: Bool
        var position: Double
        var date: Date
    }

    @Published private(set) var track: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    /// Blurred once when the cover arrives, so the tile never re-blurs while drawing.
    @Published private(set) var blurredArtwork: NSImage?
    private var position: Double = 0
    @Published private(set) var positionDate = Date()
    private var snapshots: [Player: Snapshot] = [:]
    private var current: Player?
    private let scriptQueue = DispatchQueue(label: "dock911.applescript")

    init() {
        for player in Player.allCases {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(playbackChanged), name: player.notification, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appTerminated),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        for player in Player.allCases where player.isRunning { readCurrentTrack(player) }
    }

    func position(at date: Date) -> Double {
        isPlaying ? position + date.timeIntervalSince(positionDate) : position
    }

    // MARK: Reading

    @objc private func playbackChanged(_ note: Notification) {
        guard let player = Player.allCases.first(where: { $0.notification == note.name }),
              let info = note.userInfo else { return }
        let state = info["Player State"] as? String ?? ""
        guard state != "Stopped" else { return forget(player) }
        let playing = state == "Playing"
        let name = info["Name"] as? String ?? ""
        let artist = info["Artist"] as? String ?? ""

        switch player {
        case .spotify:
            store(Track(id: info["Track ID"] as? String ?? "", name: name, artist: artist,
                        album: info["Album"] as? String ?? "",
                        duration: (info["Duration"] as? Double ?? 0) / 1000, player: .spotify),
                  playing: playing, position: info["Playback Position"] as? Double)
        case .music:
            // Music doesn't say where in the song it is: a new song starts at 0, a paused one keeps its place,
            // and the lyrics ask for the exact position while they are open.
            store(Track(id: "\(name)|\(artist)", name: name, artist: artist, album: info["Album"] as? String ?? "",
                        duration: (info["Total Time"] as? Double ?? 0) / 1000, player: .music),
                  playing: playing, position: nil)
        }
    }

    @objc private func appTerminated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let player = Player.allCases.first(where: { $0.bundleID == app?.bundleIdentifier }) { forget(player) }
    }

    /// Records what a player says, then shows it if it is the one being listened to.
    private func store(_ newTrack: Track, playing: Bool, position: Double?) {
        let player = newTrack.player
        let previous = snapshots[player]
        let resolved: Double
        if let position {
            resolved = position
        } else if let previous, previous.track.id == newTrack.id {
            resolved = previous.playing ? previous.position + Date().timeIntervalSince(previous.date) : previous.position
        } else {
            resolved = 0
        }
        snapshots[player] = Snapshot(track: newTrack, playing: playing, position: resolved, date: Date())
        // The app that starts playing takes the widget; a paused one keeps it until another plays.
        if playing || current == nil || current == player || snapshots[current!] == nil {
            current = player
        }
        publish()
    }

    private func forget(_ player: Player) {
        snapshots[player] = nil
        if current == player {
            current = snapshots.first(where: { $0.value.playing })?.key ?? snapshots.keys.first
        }
        publish()
    }

    private func publish() {
        guard let current, let snapshot = snapshots[current] else {
            track = nil
            isPlaying = false
            artwork = nil
            blurredArtwork = nil
            return
        }
        position = snapshot.position
        positionDate = snapshot.date
        isPlaying = snapshot.playing
        if snapshot.track.id != track?.id || snapshot.track.player != track?.player {
            artwork = nil
            blurredArtwork = nil
            loadArtwork(for: snapshot.track)
        }
        if snapshot.track != track { track = snapshot.track }
    }

    /// At launch the apps have announced nothing yet, so we ask once what is playing.
    private func readCurrentTrack(_ player: Player) {
        // Music's notifications carry no stable id, so a Music song is known by its name and artist.
        let idProperty = player == .spotify ? "id of t" : "(name of t) & \"|\" & (artist of t)"
        let source = """
        tell application "\(player.scriptName)"
            if player state is stopped then return "stopped"
            set t to current track
            return (player state as string) & linefeed & \(idProperty) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & (duration of t) & linefeed & (player position as string)
        end tell
        """
        runScript(source) { [weak self] output in
            guard let self, let output else { return }
            let lines = output.components(separatedBy: "\n")
            guard lines.count >= 7 else { return }
            // Spotify gives milliseconds, Music seconds.
            let duration = Self.number(lines[5]) / (player == .spotify ? 1000 : 1)
            self.store(Track(id: lines[1], name: lines[2], artist: lines[3], album: lines[4],
                             duration: duration, player: player),
                       playing: lines[0] == "playing", position: Self.number(lines[6]))
        }
    }

    /// Asks the player exactly where it is, to keep the lyrics in time after a seek.
    func syncPosition() {
        guard let track, track.player.isRunning else { return }
        let player = track.player
        runScript("tell application \"\(player.scriptName)\" to return (player position as string)", logErrors: false) { [weak self] output in
            guard let self, let output, let snapshot = self.snapshots[player], snapshot.track.id == track.id else { return }
            let position = Self.number(output)
            guard abs(position - self.position(at: Date())) > 0.4 else { return }
            self.snapshots[player]?.position = position
            self.snapshots[player]?.date = Date()
            if self.current == player { self.publish() }
        }
    }

    /// AppleScript writes decimals with the system's separator ("12,5" in French).
    private static func number(_ text: String) -> Double {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    // MARK: Buttons

    func playPause() {
        guard let player = track?.player else { return }
        // Answer the click straight away; the app confirms right after.
        snapshots[player]?.position = position(at: Date())
        snapshots[player]?.date = Date()
        snapshots[player]?.playing.toggle()
        publish()
        runScript("tell application \"\(player.scriptName)\" to playpause")
    }

    /// Jumps to a point in the song, from the player's progress bar.
    func seek(to seconds: Double) {
        guard let player = track?.player else { return }
        snapshots[player]?.position = seconds
        snapshots[player]?.date = Date()
        publish()
        // AppleScript reads "." as the decimal point in any language.
        let value = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), seconds)
        runScript("tell application \"\(player.scriptName)\" to set player position to \(value)")
    }

    func next() {
        guard let player = track?.player else { return }
        runScript("tell application \"\(player.scriptName)\" to next track")
    }

    func previous() {
        guard let player = track?.player else { return }
        runScript("tell application \"\(player.scriptName)\" to previous track")
    }

    func openPlayer() {
        guard let player = track?.player,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    private func runScript(_ source: String, logErrors: Bool = true, completion: (@MainActor (String?) -> Void)? = nil) {
        scriptQueue.async {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
            if let error, logErrors { log.error("AppleScript failed: \(error, privacy: .public)") }
            DispatchQueue.main.async { completion?(result) }
        }
    }

    // MARK: Cover

    private func loadArtwork(for track: Track) {
        Task {
            guard let imageURL = await Self.artworkURL(for: track),
                  let (imageData, _) = try? await URLSession.shared.data(from: imageURL),
                  let image = NSImage(data: imageData),
                  self.track?.id == track.id else { return }
            artwork = image
            blurredArtwork = Self.blur(imageData)
        }
    }

    /// Covers come from public endpoints, no account or key: Spotify's oEmbed, and Apple's search for Music.
    private static func artworkURL(for track: Track) async -> URL? {
        switch track.player {
        case .spotify:
            let parts = track.id.split(separator: ":")
            guard parts.count == 3,
                  let url = URL(string: "https://open.spotify.com/oembed?url=https://open.spotify.com/\(parts[1])/\(parts[2])")
            else { return nil }
            struct OEmbed: Decodable { let thumbnail_url: String }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let embed = try? JSONDecoder().decode(OEmbed.self, from: data) else { return nil }
            return URL(string: embed.thumbnail_url)
        case .music:
            var components = URLComponents(string: "https://itunes.apple.com/search")!
            components.queryItems = [URLQueryItem(name: "term", value: "\(track.artist) \(track.name)"),
                                     URLQueryItem(name: "entity", value: "song"),
                                     URLQueryItem(name: "limit", value: "1")]
            struct Search: Decodable {
                struct Result: Decodable { let artworkUrl100: String? }
                let results: [Result]
            }
            guard let url = components.url,
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let search = try? JSONDecoder().decode(Search.self, from: data),
                  let small = search.results.first?.artworkUrl100 else { return nil }
            return URL(string: small.replacingOccurrences(of: "100x100", with: "600x600"))
        }
    }

    private static func blur(_ data: Data) -> NSImage? {
        guard let input = CIImage(data: data) else { return nil }
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: 24)
            .cropped(to: input.extent)
        guard let cgImage = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: input.extent.size)
    }
}
