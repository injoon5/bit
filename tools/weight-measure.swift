// Measures how heavy Korean reads next to Latin for each existing Nanum Myeongjo cut under each
// New York weight (existing cuts only, nothing synthesized). No app, no window: Core Text into a bitmap.
//
//   swift tools/weight-measure.swift [out.png]
//
// For each setting it sets the same Korean and Latin sentences and reports:
//   ink    the Korean lines' ink per em² over the Latin lines' (typographic color)
//   stem   the vertical stem of ㅣ over the stem of l (what perf-a measured)
// The reference is Apple's own pairing, SF with Apple SD Gothic Neo: the setting whose ink
// ratio is closest to the reference's reads as one weight. With a path, it also draws every
// setting into one PNG to look at.

import AppKit
import CoreText
if ["-h", "--help"].contains(CommandLine.arguments.dropFirst().first ?? "") { print(((try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? "").split(separator: "\n").prefix { $0.hasPrefix("//") }.map { $0.dropFirst(3) }.joined(separator: "\n")); exit(0) }

let fontsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Packages/BitTextKit/Sources/BitTextKit/Resources/Fonts")
let nanum = ["NanumMyeongjo-Regular", "NanumMyeongjo-Bold", "NanumMyeongjo-ExtraBold"].map { fontsDir.appendingPathComponent("\($0).ttf") }
CTFontManagerRegisterFontURLs(nanum as CFArray, .process, true, nil)

let hangulScale: CGFloat = 0.93

struct Setting {
    var name: String
    var serif: Bool
    var weight: NSFont.Weight
    /// The Hangul face in the cascade (nil: the system's own fallback).
    var hangul: String?
}

func font(_ s: Setting, size: CGFloat) -> CTFont {
    var d = NSFont.systemFont(ofSize: size, weight: s.weight).fontDescriptor
    if s.serif, let serif = d.withDesign(.serif) { d = serif }
    guard let hangul = s.hangul else { return CTFontCreateWithFontDescriptor(d as CTFontDescriptor, size, nil) }
    var t = CGAffineTransform(a: hangulScale, b: 0, c: 0, d: hangulScale, tx: 0, ty: 0)
    let entry = CTFontDescriptorCreateWithAttributes([
        kCTFontNameAttribute: hangul,
        kCTFontMatrixAttribute: Data(bytes: &t, count: MemoryLayout<CGAffineTransform>.size) as CFData,
    ] as CFDictionary)
    let cascaded = CTFontDescriptorCreateCopyWithAttributes(d as CTFontDescriptor, [kCTFontCascadeListAttribute: [entry] as CFArray] as CFDictionary)
    return CTFontCreateWithFontDescriptor(cascaded, size, nil)
}

func line(_ text: String, _ s: Setting, size: CGFloat, white: Bool = false) -> CTLine {
    CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font(s, size: size),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): white ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0, alpha: 1),
    ]))
}

/// A line drawn black on white (or white on black) at `scale`, as coverage 0…1 per pixel.
func render(_ l: CTLine, size: CGFloat, scale: CGFloat, dark: Bool = false) -> (pixels: [UInt8], w: Int, h: Int, advance: CGFloat) {
    let advance = CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil))
    let w = Int((advance + 8) * scale), h = Int(size * 2 * scale)
    var pixels = [UInt8](repeating: dark ? 0 : 255, count: w * h)
    pixels.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        ctx.setShouldSmoothFonts(false)
        ctx.textPosition = CGPoint(x: 4, y: size * 0.6)
        CTLineDraw(l, ctx)
    }
    return (pixels, w, h, advance)
}

/// Ink per em²: covered area (in points²) over advance × size.
func ink(_ text: String, _ s: Setting, size: CGFloat) -> Double {
    let scale: CGFloat = 8
    let r = render(line(text, s, size: size), size: size, scale: scale)
    var sum = 0.0
    for p in r.pixels { sum += Double(255 - p) / 255 }
    return sum / Double(scale * scale) / Double(r.advance * size)
}

/// The width of the vertical stem of a glyph, in points: the widest run of ink on the row through the middle of its height.
func stem(_ glyph: String, _ s: Setting, size: CGFloat) -> Double {
    let scale: CGFloat = 16
    let r = render(line(glyph, s, size: size), size: size, scale: scale)
    // Rows that hold ink, then the median row of them.
    let rows = (0..<r.h).filter { y in (0..<r.w).contains { r.pixels[y * r.w + $0] < 128 } }
    guard !rows.isEmpty else { return 0 }
    var widths: [Int] = []
    for y in rows[(rows.count * 2 / 5)...(rows.count * 3 / 5)] {
        var best = 0, run = 0
        for x in 0..<r.w {
            if r.pixels[y * r.w + x] < 128 { run += 1; best = max(best, run) } else { run = 0 }
        }
        widths.append(best)
    }
    widths.sort()
    return Double(widths[widths.count / 2]) / Double(scale)
}

let korean = [
    "좋은 도구는 조용하다. 필요할 때만 나타나고, 나머지 시간에는 글이 주인공이다.",
    "마지막 문단을 다시 쓰고, 소리 내어 읽어 본 다음, 하룻밤을 묵힌다.",
    "한글과 영어가 섞여도 한 줄의 무게는 같아야 한다고 생각한다.",
    "책장에 꽂힌 책들을 겨울 동안 천천히 읽기로 했다.",
]
let latin = [
    "Good tools are quiet. They show up when you need them, and the writing leads.",
    "Rewrite the last paragraph, read it out loud, and then sleep on it.",
    "Mixed lines should carry one weight, whichever script they are set in.",
    "The books on the shelf are for reading slowly through the winter.",
]

func report(_ title: String, reference: Setting, _ settings: [Setting], stems: (hangul: String, latin: String), sizes: [CGFloat]) {
    print("\n\(title)")
    print("setting".padding(toLength: 46, withPad: " ", startingAt: 0) + sizes.map { "ink@\(Int($0))  stem@\(Int($0))".padding(toLength: 22, withPad: " ", startingAt: 0) }.joined())
    for s in [reference] + settings {
        var row = s.name.padding(toLength: 46, withPad: " ", startingAt: 0)
        for size in sizes {
            let k = korean.map { ink($0, s, size: size) }.reduce(0, +) / Double(korean.count)
            let l = latin.map { ink($0, s, size: size) }.reduce(0, +) / Double(latin.count)
            let st = stem(stems.hangul, s, size: size) / max(0.001, stem(stems.latin, s, size: size))
            row += String(format: "%.3f   %3.0f %%", k / l, st * 100).padding(toLength: 22, withPad: " ", startingAt: 0)
        }
        print(row)
    }
}

// Only the cuts that exist: each New York weight against each Nanum cut.
func cuts(_ label: String, _ weight: NSFont.Weight) -> [Setting] {
    [("Regular", "NanumMyeongjo"), ("Bold", "NanumMyeongjoBold"), ("ExtraBold", "NanumMyeongjoExtraBold")].map {
        Setting(name: "New York \(label) + Nanum \($0.0)", serif: true, weight: weight, hangul: $0.1)
    }
}
let body = cuts("Regular", .regular)
let medium = cuts("Medium", .medium)
let strong = cuts("Semibold", .semibold)
let heavy = cuts("Bold", .bold)

report("Body (regular)", reference: Setting(name: "SF + Apple SD Gothic Neo (reference)", serif: false, weight: .regular, hangul: nil),
       body, stems: ("ㅣ", "l"), sizes: [16, 17, 32])
report("Strong and headings (semibold)", reference: Setting(name: "SF Semibold + SD Gothic (reference)", serif: false, weight: .semibold, hangul: nil),
       strong, stems: ("ㅣ", "l"), sizes: [16, 17, 22])
report("Links (medium)", reference: Setting(name: "SF Medium + SD Gothic (reference)", serif: false, weight: .medium, hangul: nil),
       medium, stems: ("ㅣ", "l"), sizes: [16, 17])
report("Title and H1 (bold)", reference: Setting(name: "SF Bold + SD Gothic (reference)", serif: false, weight: .bold, hangul: nil),
       heavy, stems: ("ㅣ", "l"), sizes: [26, 32, 34])

// A sheet to look at: every body and strong setting, light and dark.
if CommandLine.arguments.count > 1 {
    let rows = [Setting(name: "SF + Apple SD Gothic Neo (reference)", serif: false, weight: .regular, hangul: nil)] + body + strong
    let sample = "Good tools are quiet. 좋은 도구는 조용하다. Mixed lines keep one weight, 한글과 English가 섞여도."
    let size: CGFloat = 17, scale: CGFloat = 2, rowH: CGFloat = 52, width: CGFloat = 860
    let h = rowH * CGFloat(rows.count) * 2
    let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(h * scale), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: scale, y: scale)
    for dark in [false, true] {
        let top = dark ? h / 2 : h
        ctx.setFillColor(dark ? CGColor(gray: 0.11, alpha: 1) : CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: top - h / 2, width: width, height: h / 2))
        for (i, s) in rows.enumerated() {
            let y = top - CGFloat(i + 1) * rowH
            let label = CTLineCreateWithAttributedString(NSAttributedString(string: s.name, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.system, 10, nil)!,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.5, alpha: 1)]))
            ctx.textPosition = CGPoint(x: 16, y: y + 34)
            CTLineDraw(label, ctx)
            ctx.textPosition = CGPoint(x: 16, y: y + 12)
            CTLineDraw(line(sample, s, size: size, white: dark), ctx)
        }
    }
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    print("\nsheet: \(CommandLine.arguments[1])")
}
