import Foundation
import CoreText
import QuartzCore
import PDFKit
import BitKit
import BitTextKit
import TypstKit
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

/// Markdown → Typst → A4 PDF with a print template (M3), shared by both apps.
enum PDFRendering {

    struct Result {
        let pdf: Data
        let typstSource: String
        let compileMs: Double
    }

    /// Font files for Typst: the system faces the templates use (New York and
    /// its italic, Apple SD Gothic Neo), found through Core Text so it works on
    /// macOS and iOS, plus every bundled print font.
    static let fontURLs: [URL] = {
        let size: CGFloat = 12
        // System UI fonts must be reached through descriptors (by name, Core
        // Text hands back Times New Roman).
        var serif = PlatformFont.systemFont(ofSize: size).fontDescriptor
        if let s = serif.withDesign(.serif) { serif = s }
        var urls = [serif, serif.withItalic()].compactMap { d -> URL? in
            let f = PlatformFont(descriptor: d, size: size) ?? PlatformFont.systemFont(ofSize: size)
            return CTFontCopyAttribute(f as CTFont, kCTFontURLAttribute) as? URL
        }
        let gothic = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, size, nil)
        if let url = CTFontCopyAttribute(gothic, kCTFontURLAttribute) as? URL { urls.append(url) }
        urls.append(contentsOf: BitFonts.printFontURLs)
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }()

    /// What a page prints with: its own choice, or the default.
    static func choice(for page: Page?) -> PrintChoice {
        PrintChoice(stored: page?.printTemplate)
    }

    /// The print font: the explicit choice, else the page's Aa font (SF Pro → Pretendard).
    static func font(_ choice: PrintChoice, pageFont: PageFont) -> PrintFont {
        choice.font ?? (pageFont == .newYork ? .serif : .sans)
    }

    /// Keeps a picked choice on the page (synced): the template, and the font
    /// only if it differs from the one the page's Aa font gives.
    static func remember(_ choice: PrintChoice, pageId: String?, pageFont: PageFont) {
        var stored = choice
        if let f = choice.font, f == font(PrintChoice(template: choice.template), pageFont: pageFont) { stored.font = nil }
        guard let pageId, App.store.page(pageId)?.printTemplate != stored.stored else { return }
        Task { try? await App.store.setPrintTemplate(pageId, stored.stored) }
    }

    /// "3 pages, A4".
    static func pageCount(_ pdf: Data) -> String {
        let n = PDFDocument(data: pdf)?.pageCount ?? 0
        return n == 1 ? "1 page, A4" : "\(n) pages, A4"
    }

    static func options(for page: Page?, choice: PrintChoice, pageFont: PageFont) -> TypstRenderer.Options {
        let iso: String? = page.map { p in p.dailyDate ?? DailyNotes.isoDate(p.updatedAt) }
        return TypstRenderer.Options(template: choice.template, bodyFont: font(choice, pageFont: pageFont), date: iso)
    }

    // MARK: - Math on screen (M3)

    /// Formula images for the editor, from the same Typst and math font as print.
    static func installMathRenderer() {
        let fonts = BitFonts.printFontURLs.filter { $0.lastPathComponent.hasPrefix("NewCM") }
        MathImages.renderer = { @Sendable latex, display, size in
            let math = MathConvert.typst(latex)
            let source = """
            #set page(width: auto, height: auto, margin: (x: 1pt, y: \(display ? 3 : 1)pt), fill: black)
            #set text(size: \(size)pt, fill: white, font: "New Computer Modern", top-edge: "bounds", bottom-edge: "bounds")
            #show math.equation: set text(font: "New Computer Modern Math")
            \(display ? "$ \(math) $" : "$\(math)$")
            """
            guard let pdf = try? Typst.compileSync(source, fonts: fonts),
                  let provider = CGDataProvider(data: pdf as CFData), let doc = CGPDFDocument(provider), let page = doc.page(at: 1) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            let scale: CGFloat = 3
            let w = Int((box.width * scale).rounded(.up)), h = Int((box.height * scale).rounded(.up))
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            ctx.drawPDFPage(page)
            guard let image = ctx.makeImage() else { return nil }
            return MathImages.Image(mask: image, size: box.size, scale: scale)
        }
    }

    static func render(markdown: String, options: TypstRenderer.Options) async throws -> Result {
        // Images: the page's blobs, named with extensions, in a folder Typst may read.
        let (root, path) = AttachmentServices.printRoot(for: markdown)
        var o = options
        o.imagePath = path
        let source = TypstRenderer.render(markdown, options: o)
        let t0 = CACurrentMediaTime()
        let pdf = try await Typst.pdf(from: source, fonts: fontURLs, root: root)
        return Result(pdf: pdf, typstSource: source, compileMs: (CACurrentMediaTime() - t0) * 1000)
    }

    /// The first page as an image `width` points wide (template previews).
    static func thumbnail(_ pdf: Data, width: CGFloat) -> PlatformImage? {
        guard let page = PDFDocument(data: pdf)?.page(at: 0) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        let size = CGSize(width: width, height: (width * bounds.height / bounds.width).rounded())
        return page.thumbnail(of: size, for: .mediaBox)
    }
}
