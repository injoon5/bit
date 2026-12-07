// Renders symbols to PNG for src/symbols/preview.html: real SF Symbols by
// name, and bit's own from a compiled asset catalog (so what the page shows
// is what Xcode makes of the templates). Run by render-symbols.sh.
// Usage: swift render-symbols.swift <Assets.car dir> <out dir> <custom,names> <sf,names>
import AppKit

let args = CommandLine.arguments
let bundleDir = URL(fileURLWithPath: args[1]), out = URL(fileURLWithPath: args[2])
let custom = args[3].split(separator: ",").map(String.init), system = args[4].split(separator: ",").map(String.init)
let bundle = Bundle(url: bundleDir)!
let weights: [(String, NSFont.Weight)] = [("ultralight", .ultraLight), ("regular", .regular), ("semibold", .semibold), ("black", .black)]
let point: CGFloat = 100, canvas = CGSize(width: 200, height: 160), scale: CGFloat = 2

func render(_ image: NSImage, to url: URL) -> CGRect {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * scale), pixelsHigh: Int(canvas.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = canvas
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // The alignment rect's centre on the canvas centre, as a label or an empty state places it.
    let a = image.alignmentRect
    let origin = CGPoint(x: (canvas.width - a.width) / 2 - a.minX, y: (canvas.height - a.height) / 2 - a.minY)
    image.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    // Ink bounds in points, from the canvas centre.
    var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
    for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
    return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale, width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
}

try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (label, weight) in weights {
    let config = NSImage.SymbolConfiguration(pointSize: point, weight: weight, scale: .small)
    for name in custom {
        guard let image = bundle.image(forResource: name)?.withSymbolConfiguration(config) else { print("MISSING custom \(name)"); continue }
        let ink = render(image, to: out.appendingPathComponent("\(name)-\(label).png"))
        print(name, label, "align", image.alignmentRect.size, "ink", ink)
    }
    for name in system {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { print("MISSING sf \(name)"); continue }
        let ink = render(image, to: out.appendingPathComponent("sf-\(name)-\(label).png"))
        print("sf", name, label, "align", image.alignmentRect.size, "ink", ink)
    }
}
