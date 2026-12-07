import AppKit
import ImageIO

/// The Wallpaper theme's colours: the glass is tinted with the wallpaper's bottom edge, where the dock sits,
/// and the accent is the wallpaper's most present vivid hue, made bright enough to read on glass.
@MainActor
final class WallpaperColors {
    private let settings: DockSettings
    private var timer: Timer?
    private var lastWallpaper = ""

    init(settings: DockSettings) {
        self.settings = settings
        update()
        // macOS has no public "wallpaper changed" event; checking twice a minute costs nothing.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func update(force: Bool = false) {
        guard settings.followsWallpaper,
              let screen = NSScreen.screens.first,
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)"
        guard force || key != lastWallpaper else { return }
        lastWallpaper = key
        DispatchQueue.global(qos: .utility).async {
            guard let colors = Self.colors(from: url) else { return }
            DispatchQueue.main.async { [weak self] in self?.settings.setWallpaperColors(tint: colors.tint, accent: colors.accent) }
        }
    }

    private nonisolated static func colors(from url: URL) -> (tint: String, accent: String)? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Weigh each hue by how vivid its pixels are; greys and shadows don't count.
        let binCount = 36
        var weights = [Double](repeating: 0, count: binCount)
        var sums = [(r: Double, g: Double, b: Double)](repeating: (0, 0, 0), count: binCount)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let color = NSColor(srgbRed: CGFloat(pixels[i]) / 255, green: CGFloat(pixels[i + 1]) / 255,
                                blue: CGFloat(pixels[i + 2]) / 255, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            guard saturation > 0.2, brightness > 0.2 else { continue }
            let weight = Double(saturation * brightness)
            let bin = min(Int(hue * CGFloat(binCount)), binCount - 1)
            weights[bin] += weight
            sums[bin].r += Double(color.redComponent) * weight
            sums[bin].g += Double(color.greenComponent) * weight
            sums[bin].b += Double(color.blueComponent) * weight
        }
        // The bottom third, where the dock sits (row 0 of the buffer is the top of the image).
        var bottom = (r: 0.0, g: 0.0, b: 0.0)
        let firstRow = height * 2 / 3
        for y in firstRow..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                bottom.r += Double(pixels[i]); bottom.g += Double(pixels[i + 1]); bottom.b += Double(pixels[i + 2])
            }
        }
        let count = Double(max((height - firstRow) * width, 1)) * 255
        let average = NSColor(srgbRed: bottom.r / count, green: bottom.g / count, blue: bottom.b / count, alpha: 1)
        var tintHue: CGFloat = 0, tintSaturation: CGFloat = 0, tintBrightness: CGFloat = 0
        average.getHue(&tintHue, saturation: &tintSaturation, brightness: &tintBrightness, alpha: nil)
        // Dark enough for white text on top, with a hint of the wallpaper's colour.
        let tint = NSColor(hue: tintHue, saturation: min(tintSaturation, 0.45), brightness: min(max(tintBrightness * 0.5, 0.12), 0.2), alpha: 1)

        // A hue and its neighbours together, so a gradient isn't split across bins.
        let smoothed = weights.indices.map { weights[($0 + binCount - 1) % binCount] + weights[$0] + weights[($0 + 1) % binCount] }
        guard let best = smoothed.indices.max(by: { smoothed[$0] < smoothed[$1] }), weights[best] > 0 else {
            return (tint.hexString, "FFFFFF") // a grey wallpaper: white accent
        }
        let vivid = NSColor(srgbRed: sums[best].r / weights[best], green: sums[best].g / weights[best],
                            blue: sums[best].b / weights[best], alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        vivid.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        let readable = NSColor(hue: hue, saturation: min(max(saturation, 0.5), 0.8),
                               brightness: max(brightness, 0.8), alpha: 1)
        return (tint.hexString, readable.hexString)
    }
}
