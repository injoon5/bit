import QuartzCore
import CoreGraphics
import Foundation

/// A progressive blur for content that is cut off at the bottom of its view (a link's
/// preview): its last lines go out of focus, more the lower they are, and fade out, so the
/// content ends softly, not at a hard edge.
///
/// The blur is Core Animation's own variable blur, the filter the system's bars use over
/// scrolling content. It is private (`CAFilter`, type `variableBlur`), so everything about it
/// is asked for at run time; where the class, the type or its inputs are missing there is no
/// filter, and the fade alone stays (a gradient, which needs nothing private).
@MainActor
enum BottomBlur {
    /// How much of the bottom it covers, and the blur's radius at the very bottom.
    static let reach: CGFloat = 76
    static let radius: CGFloat = 7

    /// The filter for a layer `height` points high at `scale`, or nil where the system has none.
    /// `opaque`: the layer has a background of its own. Only then are the blur's edges
    /// normalized (the filter's own option, so the blur doesn't pull in transparency at the
    /// layer's edge): on a layer with a clear background, a popover's text over its material,
    /// that option paints the whole layer black (seen on macOS 27).
    static func filter(height: CGFloat, scale: CGFloat, opaque: Bool) -> Any? {
        guard height > reach, let type = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let make = NSSelectorFromString("filterWithType:")
        guard type.responds(to: make), let filter = type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
              let mask = mask(height: height, scale: scale) else { return nil }
        for key in ["inputRadius", "inputMaskImage", "inputNormalizeEdges"] where !Self.accepts(filter, key) { return nil }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(mask, forKey: "inputMaskImage")
        if opaque { filter.setValue(true, forKey: "inputNormalizeEdges") }
        return filter
    }

    /// Whether the filter says it has an input of that name (its own list of them, when it gives one).
    private static func accepts(_ filter: NSObject, _ key: String) -> Bool {
        let list = NSSelectorFromString("inputKeys")
        guard filter.responds(to: list), let keys = filter.perform(list)?.takeUnretainedValue() as? [String], !keys.isEmpty else { return true }
        return keys.contains(key)
    }

    /// The blur's amount over the layer, as an image's alpha: none down to `reach` above the
    /// bottom, then rising to full at the bottom (eased, so the blur comes in gently).
    private static func mask(height: CGFloat, scale: CGFloat) -> CGImage? {
        let rows = max(2, Int((height * scale).rounded()))
        guard let context = CGContext(data: nil, width: 4, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let stops: [CGFloat] = [0, 0.25, 0.5, 0.75, 1]
        let colors = stops.map { CGColor(red: 0, green: 0, blue: 0, alpha: (1 - $0) * (1 - $0)) } as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: stops) else { return nil }
        // (A bitmap context's origin is its bottom left.)
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: reach * scale), options: [])
        return context.makeImage()
    }

    /// The fade that goes with it: opaque down to `reach * 0.7` above the bottom, clear at the
    /// bottom. `bottomIsZero`: the layer's y runs up from its bottom (a plain AppKit view's).
    static func fadeMask(bounds: CGRect, bottomIsZero: Bool) -> CAGradientLayer {
        let mask = CAGradientLayer()
        mask.frame = bounds
        let part = min(0.9, reach * 0.7 / max(bounds.height, 1))
        mask.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0.55), CGColor(gray: 0, alpha: 0)]
        mask.locations = [0, NSNumber(value: Double(1 - part)), NSNumber(value: Double(1 - part * 0.4)), 1]
        mask.startPoint = CGPoint(x: 0.5, y: bottomIsZero ? 1 : 0)
        mask.endPoint = CGPoint(x: 0.5, y: bottomIsZero ? 0 : 1)
        return mask
    }
}
