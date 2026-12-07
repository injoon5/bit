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

/// Markdown → Typst → A4 PDF with a print template, shared by both apps.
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

    /// A template as the print sheets offer it: the font only where the template has a choice.
    static func choice(_ template: PrintTemplate, font: PrintFont) -> PrintChoice {
        PrintChoice(template: template, font: template.hasFontChoice ? font : nil)
    }

    /// The exported PDF's file name: the page's title, as Markdown and CSV exports name files.
    static func fileName(pageId: String?) -> String {
        MarkdownExporter.fileName(pageId.flatMap { App.store.page($0)?.displayTitle } ?? PageText.untitled) + ".pdf"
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

    // MARK: - Math on screen

    /// Formula images for the editor, from the same Typst and math font as print.
    static func installMathRenderer() {
        MathImages.renderer = { @Sendable latex, display, size in
            let source = MathTypst.source(latex, display: display, size: Double(size), for: .mask)
            guard let pdf = try? Typst.compileSync(source, fonts: MathTypst.fonts),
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

/// A formula through the embedded Typst, in the print math font: the editor's
/// formula images and the share page's SVG.
nonisolated enum MathTypst {
    static let fonts = BitFonts.printFontURLs.filter { $0.lastPathComponent.hasPrefix("NewCM") }

    enum Target {
        /// White on black with a hairline margin, cut at the ink (the editor draws it as a mask).
        case mask
        /// No margin, the line's full height, no page fill (the share page's inline SVG:
        /// a white page drew a white box behind the formula in dark mode).
        case svg
    }

    static func source(_ latex: String, display: Bool, size: Double, for target: Target) -> String {
        let page: String, text: String
        switch target {
        case .mask:
            page = "margin: (x: 1pt, y: \(display ? 3 : 1)pt), fill: black"
            text = #"fill: white, font: "New Computer Modern", top-edge: "bounds", bottom-edge: "bounds""#
        case .svg:
            page = "margin: 0pt, fill: none"
            text = #"font: "New Computer Modern", top-edge: "ascender", bottom-edge: "descender""#
        }
        let math = MathConvert.typst(latex)
        return """
        #set page(width: auto, height: auto, \(page))
        #set text(size: \(size)pt, \(text))
        #show math.equation: set text(font: "New Computer Modern Math")
        \(display ? "$ \(math) $" : "$\(math)$")
        """
    }
}
