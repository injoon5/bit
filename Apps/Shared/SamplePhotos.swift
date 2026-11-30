import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import BitKit

/// Four drawn "photos" for M7's samples (`-BitSeedM7`): skies, hills and a
/// sun, different shapes and colors, so widths, captions and galleries show
/// on a scratch store without real photos.
nonisolated enum SamplePhotos {
    static func make() -> [Store.DemoFile] {
        let specs: [(name: String, w: Int, h: Int, top: (CGFloat, CGFloat, CGFloat), bottom: (CGFloat, CGFloat, CGFloat), hill: (CGFloat, CGFloat, CGFloat))] = [
            ("Temple.jpg", 1600, 1067, (0.98, 0.78, 0.55), (0.95, 0.55, 0.42), (0.55, 0.16, 0.12)),
            ("Moss.jpg", 1200, 900, (0.80, 0.90, 0.78), (0.55, 0.70, 0.45), (0.20, 0.38, 0.18)),
            ("Sand.jpg", 1200, 900, (0.92, 0.92, 0.88), (0.82, 0.80, 0.72), (0.45, 0.43, 0.38)),
            ("Pond.jpg", 1200, 900, (0.70, 0.82, 0.95), (0.40, 0.58, 0.78), (0.12, 0.25, 0.40)),
        ]
        return specs.compactMap { s in
            guard let data = draw(w: s.w, h: s.h, top: s.top, bottom: s.bottom, hill: s.hill) else { return nil }
            return Store.DemoFile(data: data, mime: "image/jpeg", name: s.name)
        }
    }

    private static func draw(w: Int, h: Int, top: (CGFloat, CGFloat, CGFloat), bottom: (CGFloat, CGFloat, CGFloat),
                             hill: (CGFloat, CGFloat, CGFloat)) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let gradient = CGGradient(colorsSpace: space, colors: [
                CGColor(srgbRed: bottom.0, green: bottom.1, blue: bottom.2, alpha: 1),
                CGColor(srgbRed: top.0, green: top.1, blue: top.2, alpha: 1)] as CFArray, locations: [0, 1]) else { return nil }
        let W = CGFloat(w), H = CGFloat(h)
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.9, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: W * 0.68, y: H * 0.62, width: H * 0.16, height: H * 0.16))
        for (k, shade) in [(0, 0.75), (1, 1.0)] as [(Int, CGFloat)] {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 0, y: H * (0.32 + 0.1 * CGFloat(1 - k))))
            path.addCurve(to: CGPoint(x: W, y: H * (0.28 + 0.12 * CGFloat(k))),
                          control1: CGPoint(x: W * 0.3, y: H * (0.62 - 0.1 * CGFloat(k))), control2: CGPoint(x: W * 0.6, y: H * 0.12))
            path.addLine(to: CGPoint(x: W, y: 0))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(CGColor(srgbRed: hill.0 * shade + (1 - shade) * 0.6, green: hill.1 * shade + (1 - shade) * 0.6,
                                     blue: hill.2 * shade + (1 - shade) * 0.6, alpha: 1))
            ctx.fillPath()
        }
        guard let image = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
