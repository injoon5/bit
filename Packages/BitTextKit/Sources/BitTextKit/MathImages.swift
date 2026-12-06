import Foundation
import CoreGraphics
import BitKit

/// Formula images for the editor: rendered by the app with the embedded
/// Typst (the same renderer and math font as print), cached per formula and
/// size, and drawn as masks in the text colour so they follow dark mode.
///
/// Rendering is asynchronous: a formula that isn't cached yet reserves an
/// estimated width, and the editor restyles its line when the image arrives
/// (`MathImages.didRender`).
public enum MathImages {

    nonisolated public struct Image: @unchecked Sendable {
        /// DeviceGray, white = ink. Pixel size = points × `scale`.
        public let mask: CGImage
        public let size: CGSize
        public let scale: CGFloat
        public init(mask: CGImage, size: CGSize, scale: CGFloat) {
            self.mask = mask
            self.size = size
            self.scale = scale
        }
    }

    /// Set by the app: LaTeX → a white-on-black mask (`display`: `$$` style).
    /// Called off the main thread.
    nonisolated(unsafe) public static var renderer: (@Sendable (_ latex: String, _ display: Bool, _ size: CGFloat) -> Image?)?

    public static let didRender = Notification.Name("bit.mathDidRender")

    nonisolated struct Key: Hashable, Sendable { let latex: String; let display: Bool; let size: CGFloat }
    private static var failed: Set<Key> = []
    private static var pending: Set<Key> = []

    /// The cached image, or nil (and a render is started).
    static func image(_ latex: String, display: Bool, size: CGFloat) -> Image? {
        if let i = cachedImage(latex, display: display, size: size) { return i }
        let key = Key(latex: latex, display: display, size: size)
        guard !failed.contains(key), !pending.contains(key), let renderer else { return nil }
        pending.insert(key)
        Task.detached(priority: .userInitiated) {
            let image = renderer(latex, display, size)
            await MainActor.run {
                pending.remove(key)
                if let image {
                    lock.withLock { cache.set(key, image) }
                } else { failed.insert(key) }
                NotificationCenter.default.post(name: didRender, object: nil, userInfo: ["latex": latex])
            }
        }
        return nil
    }

    /// Drawing found no image (never rendered, or evicted since): render it; `didRender` restyles its lines.
    nonisolated static func requestFromDrawing(_ latex: String, display: Bool, size: CGFloat) {
        Task { @MainActor in _ = image(latex, display: display, size: size) }
    }

    /// The cached image only (no render): drawing calls this, off the main actor.
    nonisolated static func cachedImage(_ latex: String, display: Bool, size: CGFloat) -> Image? {
        lock.withLock { cache.get(Key(latex: latex, display: display, size: size)) }
    }
    nonisolated(unsafe) private static var cache = BoundedCache<Key, Image>(limit: 600)
    nonisolated private static let lock = NSLock()

    /// Width to reserve for an inline formula: the image's, or an estimate.
    static func inlineWidth(_ latex: String, size: CGFloat) -> CGFloat {
        if let i = image(latex, display: false, size: size) { return i.size.width + 2 }
        return max(size, CGFloat(latex.count) * size * 0.42)
    }

    static func blockHeight(_ latex: String, size: CGFloat) -> CGFloat {
        let h = image(latex, display: true, size: size)?.size.height ?? size * 2
        return (h + size * 1.2).rounded(.up)
    }
}

/// A formula the fragment draws (the value of `.bitMath` and `.bitMathBlock`):
/// its LaTeX and the size styling asked for, so drawing finds the same image.
nonisolated final class MathDrawing: NSObject {
    let latex: String
    let size: CGFloat

    init(latex: String, size: CGFloat) {
        self.latex = latex
        self.size = size
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MathDrawing else { return false }
        return latex == other.latex && size == other.size
    }

    override var hash: Int { latex.hashValue ^ size.hashValue }
}
