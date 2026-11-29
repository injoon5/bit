import Foundation
import CoreText
import QuartzCore
import BitKit
import BitTextKit
import TypstKit

/// Markdown → Typst → A4 PDF, shared by both apps.
enum PDFRendering {

    struct Result {
        let pdf: Data
        let typstSource: String
        let compileMs: Double
    }

    /// Font files for Typst: the system face behind the page font (found
    /// through Core Text, so it works on macOS and iOS), its italic, the Korean
    /// fallback, and the bundled Nanum Myeongjo.
    static func fontURLs(for font: PageFont) -> [URL] {
        // System UI fonts must be reached through descriptors (by name, Core
        // Text hands back Times New Roman).
        let size: CGFloat = 12
        var regular = PlatformFont.systemFont(ofSize: size).fontDescriptor
        if font == .newYork, let serif = regular.withDesign(.serif) { regular = serif }
        let faces = [regular, regular.withItalic()]
        var urls = faces.compactMap { d -> URL? in
            let f = PlatformFont(descriptor: d, size: size) ?? PlatformFont.systemFont(ofSize: size)
            return CTFontCopyAttribute(f as CTFont, kCTFontURLAttribute) as? URL
        }
        if font == .sfPro {
            let korean = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, size, nil)
            if let url = CTFontCopyAttribute(korean, kCTFontURLAttribute) as? URL { urls.append(url) }
        }
        urls.append(contentsOf: BitFonts.bundledFontURLs)
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    static func render(markdown: String, font: PageFont) async throws -> Result {
        let source = TypstRenderer.render(markdown, font: font == .newYork ? .newYork : .sfPro)
        let fonts = fontURLs(for: font)
        let t0 = CACurrentMediaTime()
        let pdf = try await Typst.pdf(from: source, fonts: fonts)
        return Result(pdf: pdf, typstSource: source, compileMs: (CACurrentMediaTime() - t0) * 1000)
    }

    /// `-BitExportPDF <path>`: renders the sample note, writes the PDF and the
    /// generated .typ next to it, prints timing.
    static func runFromLaunchArgument(font: PageFont) async {
        guard let path = LaunchOptions.current.exportPDF else { return }
        do {
            let r = try await render(markdown: SampleDocuments.editorSample, font: font)
            // A relative path goes to the temporary folder (an iOS app can't write elsewhere).
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : FileManager.default.temporaryDirectory.appendingPathComponent(path)
            try r.pdf.write(to: url)
            try r.typstSource.write(to: url.deletingPathExtension().appendingPathExtension("typ"), atomically: true, encoding: .utf8)
            let info: [String: Any] = ["bytes": r.pdf.count, "compileMs": (r.compileMs * 10).rounded() / 10,
                                       "typst": Typst.version, "fonts": fontURLs(for: font).map(\.lastPathComponent)]
            try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
                .write(to: url.deletingPathExtension().appendingPathExtension("json"))
            benchLog("PDF \(url.path) \(r.pdf.count) bytes, compile \(Int(r.compileMs)) ms, typst \(Typst.version), fonts: \(fontURLs(for: font).map(\.lastPathComponent))")
        } catch {
            benchLog("PDF export failed: \(error)")
        }
    }
}
