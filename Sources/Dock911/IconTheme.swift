import AppKit
import SwiftUI

/// Every app keeps its real icon, set in the same glass frame, so the dock looks like one set.
enum IconTheme {
    @MainActor
    static func framed(_ icon: NSImage, accent: Color) -> NSImage {
        let renderer = ImageRenderer(content: FramedIcon(icon: icon, accent: accent, size: 128))
        renderer.scale = 2
        return renderer.nsImage ?? icon
    }
}

private struct FramedIcon: View {
    let icon: NSImage
    let accent: Color
    let size: CGFloat

    var body: some View {
        // The frame is inset like Apple's own icons, so its shadow has room.
        let tile = size * 0.86
        let shape = RoundedRectangle(cornerRadius: tile * 0.25, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: tile * 0.8, height: tile * 0.8)
                .shadow(color: .black.opacity(0.35), radius: size * 0.02, y: size * 0.01)
            // One sheen across frame and icon ties them together.
            shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.16), location: 0),
                                              .init(color: .white.opacity(0), location: 0.45)],
                                      startPoint: .top, endPoint: .bottom))
        }
        .frame(width: tile, height: tile)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.05), accent.opacity(0.5)],
                                                   startPoint: .top, endPoint: .bottom),
                                    lineWidth: 1.5))
        .shadow(color: .black.opacity(0.35), radius: size * 0.03, y: size * 0.02)
        .frame(width: size, height: size)
    }
}
