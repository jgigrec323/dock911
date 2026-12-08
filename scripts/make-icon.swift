// Renders Dock911's app icon to icon_1024.png in the current folder. To rebuild Resources/AppIcon.icns:
//   swiftc -O scripts/make-icon.swift -o /tmp/make-icon && (cd /tmp && ./make-icon)
//   then turn /tmp/icon_1024.png into an .iconset with sips and run iconutil -c icns.

import AppKit
import SwiftUI

let squircle = RoundedRectangle(cornerRadius: 185, style: .continuous)
let copper = Color(red: 0.95, green: 0.58, blue: 0.36)
let copperLight = Color(red: 1.0, green: 0.84, blue: 0.66)
let copperDark = Color(red: 0.70, green: 0.33, blue: 0.16)

struct Frame<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content
            .frame(width: 824, height: 824)
            .clipShape(squircle)
            .overlay(squircle.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.04)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 4))
            .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
            .frame(width: 1024, height: 1024)
    }
}

/// A slab of glass: tint, top light, gradient rim, inner shadow at the bottom.
func glass(width: CGFloat, height: CGFloat, radius: CGFloat, tint: Color = .white, rim: Color = copper) -> some View {
    let bar = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return bar.fill(tint.opacity(0.10))
        .overlay(bar.fill(LinearGradient(stops: [.init(color: .white.opacity(0.30), location: 0),
                                                 .init(color: .white.opacity(0.02), location: 0.5),
                                                 .init(color: .black.opacity(0.25), location: 1)],
                                         startPoint: .top, endPoint: .bottom)))
        .overlay(bar.strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.12), rim.opacity(0.85)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 5))
        .overlay(bar.inset(by: 10).strokeBorder(.white.opacity(0.06), lineWidth: 2))
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
}

/// Dock911's icon: "911" in copper neon inside a slab of black glass.
struct Neon: View {
    var body: some View {
        Frame {
            ZStack {
                Color(white: 0.03)
                RadialGradient(colors: [copper.opacity(0.25), .clear], center: .center, startRadius: 0, endRadius: 460)
                glass(width: 660, height: 290, radius: 106, tint: .black)
                    .overlay {
                        ZStack {
                            Text("911").font(.system(size: 200, weight: .black, design: .rounded))
                                .foregroundStyle(copper).blur(radius: 26).opacity(0.9)
                            Text("911").font(.system(size: 200, weight: .black, design: .rounded))
                                .foregroundStyle(copperLight)
                                .shadow(color: copper, radius: 8)
                        }
                    }
                    .offset(y: 20)
            }
        }
    }
}

MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: Neon())
    renderer.scale = 1
    let image = renderer.cgImage!
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "icon_1024.png"))
    print("icon_1024.png")
}
