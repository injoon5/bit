import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Simple drawn landscapes for the showcase: a sky gradient, a soft sun or
/// moon, layered ridges (far ones paler), and optionally water, snow or an
/// aurora. Deterministic: the same palette draws the same PNG (the same blob).
struct Landscape {
    var name: String
    var skyTop: UInt32
    var skyBottom: UInt32
    var sun: UInt32
    var sunAt: CGPoint          // 0...1, from the bottom left
    var sunRadius: CGFloat = 0.06
    var ridges: [UInt32]        // far to near
    var water: UInt32? = nil
    var snow = false
    var aurora = false
    var seed: UInt64 = 1

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    func png(width: Int = 1200, height: Int = 800) -> Data {
        let w = CGFloat(width), h = CGFloat(height)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var rng = seed &* 6364136223846793005 &+ 1442695040888963407
        func random() -> CGFloat {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((rng >> 33) % 10_000) / 10_000
        }

        // Sky.
        let sky = CGGradient(colorsSpace: space, colors: [Self.color(skyBottom), Self.color(skyTop)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h * 0.3), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        // Aurora: a few soft curtains.
        if aurora {
            for band in 0..<3 {
                let path = CGMutablePath()
                let base = h * (0.62 + CGFloat(band) * 0.07)
                path.move(to: CGPoint(x: 0, y: base))
                for x in stride(from: 0, through: w, by: 8) {
                    path.addLine(to: CGPoint(x: x, y: base + sin(x / w * .pi * 2.2 + CGFloat(band)) * h * 0.06))
                }
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setLineWidth(h * 0.09)
                ctx.setLineCap(.round)
                ctx.setStrokeColor(Self.color(band == 1 ? 0x7ff2c4 : 0x4fd3a0, alpha: 0.22))
                ctx.setShadow(offset: .zero, blur: h * 0.08, color: Self.color(0x6ff5c0, alpha: 0.6))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        // Sun or moon, with a glow.
        let c = CGPoint(x: w * sunAt.x, y: h * sunAt.y)
        let glow = CGGradient(colorsSpace: space, colors: [Self.color(sun, alpha: 0.55), Self.color(sun, alpha: 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: h * sunRadius * 5, options: [])
        ctx.setFillColor(Self.color(sun))
        ctx.fillEllipse(in: CGRect(x: c.x - h * sunRadius, y: c.y - h * sunRadius, width: h * sunRadius * 2, height: h * sunRadius * 2))

        // Ridges, far to near: summed sines with a little noise.
        let horizon = water == nil ? 0.0 : h * 0.3
        for (n, hex) in ridges.enumerated() {
            let depth = CGFloat(n) / CGFloat(max(1, ridges.count - 1))
            let span = h - horizon
            let baseY = horizon + span * (water == nil ? 0.5 - depth * 0.26 : 0.2 - depth * 0.1)
            let amp = span * (0.07 + 0.05 * (1 - depth)) * (water == nil ? 1 : 0.6)
            let f1 = 1.5 + random() * 2, f2 = 4 + random() * 4, p1 = random() * 6, p2 = random() * 6
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: horizon))
            for xi in stride(from: 0, through: width, by: 4) {
                let x = CGFloat(xi)
                let t = x / w
                let y = baseY + amp * (sin(t * .pi * f1 + p1) * 0.7 + sin(t * .pi * f2 + p2) * 0.3) + (random() - 0.5) * h * 0.004
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: w, y: horizon))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(Self.color(hex))
            ctx.fillPath()
            // Snow on the far ridges' tops.
            if snow && n < 2 {
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                ctx.setFillColor(Self.color(0xffffff, alpha: 0.75))
                ctx.fill(CGRect(x: 0, y: baseY + amp * 0.55, width: w, height: h))
                ctx.restoreGState()
            }
        }

        // Water: a gradient with the sun's path on it.
        if let water {
            let sea = CGGradient(colorsSpace: space, colors: [Self.color(water), Self.color(skyBottom)] as CFArray, locations: [0, 1])!
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: horizon))
            ctx.drawLinearGradient(sea, start: .zero, end: CGPoint(x: 0, y: horizon), options: [])
            for k in 0..<26 {
                let y = horizon * CGFloat(k) / 26
                let half = (w * 0.012 + w * 0.06 * (y / horizon)) * (0.6 + random() * 0.8)
                ctx.setFillColor(Self.color(sun, alpha: 0.35 * (0.3 + y / horizon)))
                ctx.fill(CGRect(x: c.x - half, y: y, width: half * 2, height: max(1.5, h * 0.003)))
            }
            ctx.restoreGState()
        }

        // Falling snow.
        if snow {
            ctx.setFillColor(Self.color(0xffffff, alpha: 0.85))
            for _ in 0..<160 {
                let r = 1 + random() * 2.5
                ctx.fillEllipse(in: CGRect(x: random() * w, y: random() * h, width: r * 2, height: r * 2))
            }
        }

        let image = ctx.makeImage()!
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    /// The showcase's pictures: six trip covers and one wide view.
    static let jeju = Landscape(name: "Jeju dawn.png", skyTop: 0x6d7fb8, skyBottom: 0xf6c1a8, sun: 0xfff1d6, sunAt: CGPoint(x: 0.68, y: 0.46),
                                ridges: [0x8d89a8, 0x5d5f80, 0x34375a], water: 0x2c3e62, seed: 3)
    static let kyoto = Landscape(name: "Kyoto snow.png", skyTop: 0x9fb3c8, skyBottom: 0xe6ecf1, sun: 0xffffff, sunAt: CGPoint(x: 0.25, y: 0.78),
                                 sunRadius: 0.045, ridges: [0xbfcad6, 0x8c9cad, 0x5a6878], snow: true, seed: 7)
    static let busan = Landscape(name: "Busan sea.png", skyTop: 0x3f8fd0, skyBottom: 0xbfe3f2, sun: 0xfffbe8, sunAt: CGPoint(x: 0.8, y: 0.8),
                                 sunRadius: 0.05, ridges: [0x7aa6b8, 0x4c7f94], water: 0x1d5d86, seed: 11)
    static let lisbon = Landscape(name: "Lisbon evening.png", skyTop: 0xd9785b, skyBottom: 0xf7d39b, sun: 0xfff0c2, sunAt: CGPoint(x: 0.4, y: 0.44),
                                  ridges: [0xc98a6a, 0xa0604b, 0x6e3b34], water: 0x7a4a52, seed: 19)
    static let reykjavik = Landscape(name: "Reykjavik aurora.png", skyTop: 0x0b1530, skyBottom: 0x1f3d5c, sun: 0xe8eef7, sunAt: CGPoint(x: 0.82, y: 0.84),
                                     sunRadius: 0.03, ridges: [0x203247, 0x15212f, 0x0c131c], aurora: true, seed: 23)
    static let gangneung = Landscape(name: "Gangneung morning.png", skyTop: 0x8ec5c8, skyBottom: 0xf4e6c8, sun: 0xfffaf0, sunAt: CGPoint(x: 0.3, y: 0.5),
                                     ridges: [0xa9c4b0, 0x6f9a83, 0x3f6b58], water: 0x3c7f8c, seed: 29)
    static let ridge = Landscape(name: "Evening ridge.png", skyTop: 0x3b3f73, skyBottom: 0xf3a683, sun: 0xffe3b3, sunAt: CGPoint(x: 0.55, y: 0.4),
                                 ridges: [0xb77b82, 0x87596f, 0x553d5c, 0x2c2440], seed: 31)
}
