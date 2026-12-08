<img src="docs/icon.png" width="128" alt="Dock911 icon">

# Dock911

A glass dock for macOS that replaces Apple's Dock, with widgets built in.

- **Glass themes**: ten themes, including **Wallpaper**, which tints the glass and picks the accent color from your own wallpaper and follows it when you change it.
- **Widgets**: music player for Spotify and Apple Music (cover, controls, progress), weather, battery / CPU / memory, and your Claude Code usage.
- **Lyrics**: tap the microphone on the player for karaoke-style lyrics above the dock, timed to the song. Drag the strip anywhere; the × closes it.
- **Everything you expect from a dock**: magnification, notification badges, window previews on hover, drag to reorder, drop files on apps, drag a separator to resize, auto-hide.
- **Light**: about 1 MB, under 1% CPU when idle.

Requires macOS 14 (Sonoma) or later, on Apple Silicon or Intel.

## Install

1. Download `Dock911.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move `Dock911.app` to your Applications folder.
3. Open it. macOS blocks apps from developers it doesn't know, so the first time:
   - **Right-click** `Dock911.app` → **Open** → **Open**, or
   - if macOS only offers "Move to Trash", go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

Dock911 hides Apple's Dock while it runs. **Quit Dock911** (right-click the dock background → Dock Settings… → *Quit and Restore Apple's Dock*) and Apple's Dock comes back exactly as it was.

## Permissions

macOS asks for each of these the first time the feature needs it. Every one is optional.

| Feature | Permission |
| --- | --- |
| Weather where you are | Location (or type a city in the settings) |
| Play / pause / next buttons, and keeping lyrics in time | Automation → Spotify or Music |
| Window previews on hover | Screen Recording |
| Clicking a preview brings that exact window forward | Accessibility |

After turning on Screen Recording, macOS asks to quit and reopen Dock911: accept.

Lyrics come from [LRCLIB](https://lrclib.net), a free, open lyrics database: while the lyrics are open, the song's title, artist, album and length are sent to it, nothing else. Some songs aren't in it; the strip then says so.

## Using it

- **Click** an icon to open or switch to the app; **right-click** for Quit, Keep in Dock, Remove from Dock, Change Icon…
- **Drag** an icon to reorder; drag it up and away from the dock to remove it.
- **Drop** an app from Finder onto the dock to keep it; drop a file on an app to open it with that app.
- **Widgets** move the same way: drag one to reorder it, or past the middle of the apps to put it on the other side. Drag it up and away (or right-click → Remove Widget) to remove it; right-click the dock to bring it back.
- **Drag the thin separator** up or down to resize the dock.
- **Settings**: right-click the dock background → *Dock Settings…*, or open Dock911 again from Spotlight while it runs.

### Claude Code widget

The widget shows how much of your Claude plan's 5-hour session and weekly limit you have used. Claude Code only shares these numbers with its status line, so Dock911 needs a small status line script:

```sh
cp scripts/claude-statusline.sh ~/.claude/dock911-statusline.sh
chmod +x ~/.claude/dock911-statusline.sh
```

Then add this to `~/.claude/settings.json` (if you already have a `statusLine`, this replaces it):

```json
"statusLine": {
  "type": "command",
  "command": "~/.claude/dock911-statusline.sh"
}
```

The numbers appear after your next message in Claude Code. They are only available on Claude Pro, Max and similar subscriptions. Don't use Claude Code? Turn the widget off in the settings.

## Good to know

- **Mission Control** (three-finger swipe) always shows Apple's Dock; macOS doesn't allow turning that off. While Dock911 runs, Apple's Dock is made tiny and moved to the left edge so it stays out of the way.
- The music widget works with **Spotify** only.
- Windows don't leave room for Dock911 the way they do for Apple's Dock. Use *Hide the Dock → When a window covers it* if that bothers you.

## Build from source

Needs the Xcode command line tools (`xcode-select --install`).

```sh
./build.sh     # builds, installs to ~/Applications and opens it
./release.sh   # builds a universal Dock911.zip in dist/
```

## License

[MIT](LICENSE)
