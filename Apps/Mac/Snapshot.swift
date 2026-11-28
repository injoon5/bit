import AppKit

/// `-BitSnapshot /path.png`: renders the main window into a PNG and quits.
/// Used for the M0 screenshots (screencapture needs Screen Recording permission).
enum Snapshot {
    static func write(window: NSWindow, to path: String) {
        guard let root = window.contentView else { return }
        // On macOS 27 layer contents live in the window server, so neither
        // cacheDisplay nor CALayer.render see them. The print path draws every
        // view (TextKit 2 included, no fallback since macOS 15) into a PDF.
        let pdf = root.dataWithPDF(inside: root.bounds)
        guard let rep = NSPDFImageRep(data: pdf) else { return }
        let scale: CGFloat = 2
        let size = root.bounds.size
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            rep.draw(in: NSRect(origin: .zero, size: size))
        }
        NSGraphicsContext.restoreGraphicsState()
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("BITSNAPSHOT \(path)")
    }
}
