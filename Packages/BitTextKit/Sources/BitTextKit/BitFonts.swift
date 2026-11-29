import CoreText
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The two per-page fonts (PLAN §1 "Aa" popover, §8 Fonts).
public enum PageFont: String, Sendable, CaseIterable {
    /// SF Pro; Korean falls back to Apple SD Gothic Neo through the system cascade.
    case sfPro
    /// New York; Korean in the bundled Nanum Myeongjo through a custom cascade list.
    case newYork
}

/// Builds and caches editor fonts.
///
/// New York + Nanum Myeongjo: Nanum is put in front of the system cascade list
/// (`kCTFontCascadeListAttribute`), so Core Text picks it per glyph for Hangul.
/// M0 finding: Core Text ignores a cascade entry's *size* and the translation
/// part of its matrix, but honors the matrix *scale*. So Hangul is scaled to
/// match New York (`hangulScale`); a baseline nudge is not possible this way.
public enum BitFonts {

    /// Scale applied to Nanum Myeongjo inside New York text. Nanum's Hangul is
    /// 1.34× New York's cap height at the same point size; Apple's own pairing
    /// (SF + SD Gothic Neo) is 1.25×. 0.93 brings Nanum to the same ratio.
    public static let hangulScale: CGFloat = 0.93

    private static let registerOnce: Void = {
        guard let dir = Bundle.module.url(forResource: "Fonts", withExtension: nil) else {
            assertionFailure("BitTextKit font resources missing")
            return
        }
        let urls = ["NanumMyeongjo-Regular", "NanumMyeongjo-Bold", "NanumMyeongjo-ExtraBold"]
            .map { dir.appendingPathComponent("\($0).ttf") }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }()

    /// Registers the bundled fonts for this process. Safe to call many times.
    public static func register() { _ = registerOnce }

    /// Every bundled font file (print: Pretendard, Noto Serif KR, New Computer
    /// Modern + Math, DejaVu Sans Mono, Nanum Myeongjo).
    nonisolated public static var printFontURLs: [URL] {
        guard let dir = Bundle.module.url(forResource: "Fonts", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { ["otf", "ttf"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// URLs of the bundled Nanum Myeongjo files (the editor's New York pairing).
    public static var bundledFontURLs: [URL] {
        guard let dir = Bundle.module.url(forResource: "Fonts", withExtension: nil) else { return [] }
        return ["NanumMyeongjo-Regular", "NanumMyeongjo-Bold", "NanumMyeongjo-ExtraBold"]
            .map { dir.appendingPathComponent("\($0).ttf") }
    }

    struct Key: Hashable {
        var family: PageFont
        var size: CGFloat
        var weight: CGFloat
        var italic: Bool
        var mono: Bool
    }

    private static var cache: [Key: PlatformFont] = [:]

    /// The tiny font used for collapsed (hidden) inline markers.
    public static let hidden: PlatformFont = PlatformFont.systemFont(ofSize: 0.01)

    public static func font(_ family: PageFont, size: CGFloat, weight: PlatformFontWeight = .regular,
                            italic: Bool = false, mono: Bool = false) -> PlatformFont {
        register()
        let key = Key(family: family, size: size, weight: weight.rawValue, italic: italic, mono: mono)
        if let f = cache[key] { return f }
        let font = make(key, weight: weight)
        cache[key] = font
        return font
    }

    private static func make(_ key: Key, weight: PlatformFontWeight) -> PlatformFont {
        if key.mono {
            return PlatformFont.monospacedSystemFont(ofSize: key.size, weight: weight)
        }
        var descriptor = PlatformFont.systemFont(ofSize: key.size, weight: weight).fontDescriptor
        if key.family == .newYork, let serif = descriptor.withDesign(.serif) {
            descriptor = serif
        }
        if key.italic { descriptor = descriptor.withItalic() }

        let hangul: CTFontDescriptor
        switch key.family {
        case .sfPro:
            // SF Pro already falls back to Apple SD Gothic Neo; only italic
            // needs an explicit (slanted) entry, since Hangul has no italics.
            guard key.italic else {
                return PlatformFont(descriptor: descriptor, size: key.size) ?? .systemFont(ofSize: key.size)
            }
            hangul = CTFontDescriptorCreateWithAttributes([
                kCTFontNameAttribute: sdGothicName(for: weight),
                kCTFontMatrixAttribute: matrixData(scale: 1, slant: italicSlant),
            ] as CFDictionary)
        case .newYork:
            // New York: put the weight-matched Nanum face in front of the cascade.
            hangul = CTFontDescriptorCreateWithAttributes([
                kCTFontNameAttribute: nanumName(for: weight),
                kCTFontMatrixAttribute: matrixData(scale: hangulScale, slant: key.italic ? italicSlant : 0),
            ] as CFDictionary)
        }
        let base = descriptor as CTFontDescriptor
        let cascaded = CTFontDescriptorCreateCopyWithAttributes(base, [
            kCTFontCascadeListAttribute: [hangul] as CFArray,
        ] as CFDictionary)
        let ct = CTFontCreateWithFontDescriptor(cascaded, key.size, nil)
        return ct as PlatformFont
    }

    /// PLAN §8: ≤500 → Regular, 600–700 → Bold, 800+ → ExtraBold.
    static func nanumName(for weight: PlatformFontWeight) -> String {
        if weight.rawValue >= PlatformFontWeight.heavy.rawValue { return "NanumMyeongjoExtraBold" }
        if weight.rawValue >= PlatformFontWeight.semibold.rawValue { return "NanumMyeongjoBold" }
        return "NanumMyeongjo"
    }

    /// Hangul has no italics, so `*emphasis*` would be invisible in Korean.
    /// The cascade entry gets a synthetic oblique instead (about 11°, like SF's italic angle).
    public static let italicSlant: CGFloat = 0.2

    static func sdGothicName(for weight: PlatformFontWeight) -> String {
        if weight.rawValue >= PlatformFontWeight.bold.rawValue { return "AppleSDGothicNeo-Bold" }
        if weight.rawValue >= PlatformFontWeight.semibold.rawValue { return "AppleSDGothicNeo-SemiBold" }
        if weight.rawValue >= PlatformFontWeight.medium.rawValue { return "AppleSDGothicNeo-Medium" }
        return "AppleSDGothicNeo-Regular"
    }

    private static func matrixData(scale: CGFloat, slant: CGFloat) -> CFData {
        var t = CGAffineTransform(a: scale, b: 0, c: slant * scale, d: scale, tx: 0, ty: 0)
        return Data(bytes: &t, count: MemoryLayout<CGAffineTransform>.size) as CFData
    }
}
