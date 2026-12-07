import AppKit
import SwiftUI

// Renders Dock911's app icon. To rebuild Resources/AppIcon.icns:
//   swiftc -O scripts/make-icon.swift -o /tmp/make-icon && (cd /tmp && ./make-icon)
//   then turn /tmp/icon_1024.png into an .iconset with sips and run iconutil -c icns.

/// Dock911's app icon: a wallpaper-like glow, a glass dock, the middle app magnified.
struct Icon: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 185, style: .continuous)
        ZStack {
            // Wallpaper: deep night with copper, violet and teal light.
            LinearGradient(colors: [Color(red: 0.13, green: 0.12, blue: 0.22), Color(red: 0.04, green: 0.05, blue: 0.08)],
                           startPoint: .top, endPoint: .bottom)
            Circle().fill(Color(red: 0.80, green: 0.49, blue: 0.30)).frame(width: 520).blur(radius: 140).offset(x: -190, y: -230)
            Circle().fill(Color(red: 0.45, green: 0.30, blue: 0.95)).frame(width: 480).blur(radius: 150).offset(x: 230, y: -120)
            Circle().fill(Color(red: 0.15, green: 0.75, blue: 0.70)).frame(width: 420).blur(radius: 150).offset(x: 120, y: 300)

            dock.offset(y: 150)
        }
        .frame(width: 824, height: 824)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 4))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
        .frame(width: 1024, height: 1024)
    }

    private var dock: some View {
        let bar = RoundedRectangle(cornerRadius: 58, style: .continuous)
        return ZStack(alignment: .bottom) {
            bar.fill(.white.opacity(0.13))
                .overlay(bar.fill(LinearGradient(stops: [.init(color: .white.opacity(0.28), location: 0),
                                                         .init(color: .white.opacity(0), location: 0.55)],
                                                 startPoint: .top, endPoint: .bottom)))
                .overlay(bar.strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.12),
                                                                 Color(red: 0.95, green: 0.6, blue: 0.4).opacity(0.7)],
                                                        startPoint: .top, endPoint: .bottom), lineWidth: 5))
                .frame(width: 710, height: 170)

            HStack(alignment: .bottom, spacing: 22) {
                tile([Color(red: 0.40, green: 0.65, blue: 1.0), Color(red: 0.25, green: 0.35, blue: 0.95)], size: 86, running: true)
                tile([Color(red: 0.70, green: 0.52, blue: 1.0), Color(red: 0.45, green: 0.28, blue: 0.90)], size: 112, running: false)
                tile([Color(red: 1.0, green: 0.64, blue: 0.40), Color(red: 0.84, green: 0.34, blue: 0.20)], size: 168, running: true, label: "911")
                tile([Color(red: 0.35, green: 0.90, blue: 0.60), Color(red: 0.10, green: 0.65, blue: 0.45)], size: 112, running: true)
                tile([Color(red: 1.0, green: 0.55, blue: 0.75), Color(red: 0.80, green: 0.30, blue: 0.60)], size: 86, running: false)
            }
            .padding(.bottom, 34)
        }
    }

    private func tile(_ colors: [Color], size: CGFloat, running: Bool, label: String? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        return shape
            .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .overlay(shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.35), location: 0),
                                                       .init(color: .white.opacity(0), location: 0.5)],
                                               startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 2))
            .overlay {
                if let label {
                    Text(label)
                        .font(.system(size: size * 0.34, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                }
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
            .overlay(alignment: .bottom) {
                if running {
                    Capsule().fill(Color(red: 1.0, green: 0.72, blue: 0.50)).frame(width: 34, height: 8)
                        .shadow(color: Color(red: 1.0, green: 0.6, blue: 0.3), radius: 8)
                        .offset(y: 20)
                }
            }
    }
}

MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: Icon())
    renderer.scale = 1
    guard let image = renderer.cgImage else { fatalError("render failed") }
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "icon_1024.png"))
    print("icon_1024.png", image.width, image.height)
}
