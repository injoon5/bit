import Foundation
import Testing
@testable import BitKit
@Test func zzPrintProbe() throws {
    guard let dir = ProcessInfo.processInfo.environment["BIT_PRINT_OUT"] else { return }
    let pages = ["en": SampleDocuments.printEnglish, "ko": SampleDocuments.printKorean, "speech": SampleDocuments.printSpeech]
    for t in PrintTemplate.allCases {
        for (name, md) in pages where name != "speech" || t == .speech {
            for font in [TypstRenderer.BodyFont.newYork, .sfPro] where font == .newYork || t.followsPageFont {
                let src = TypstRenderer.render(md, options: .init(template: t, bodyFont: font, date: "2026-11-29"))
                try src.write(toFile: "\(dir)/\(t.rawValue)-\(name)\(font == .sfPro ? "-sf" : "").typ", atomically: true, encoding: .utf8)
            }
        }
    }
}
