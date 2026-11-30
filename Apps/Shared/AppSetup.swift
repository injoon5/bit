import Foundation
import BitKit
@_spi(Checks) import BitTextKit

/// The process-wide hooks the packages call back into, installed first thing
/// by both apps (on the Mac before window restoration builds any editor).
enum AppSetup {
    static func install() {
        let options = LaunchOptions.current
        AttachmentServices.install(delay: options.delayImages)
        PDFRendering.installMathRenderer()
        CollectionSupport.store = App.store
        CollectionSupport.firstWeekday = { JournalSettings.firstWeekday }
        CollectionSupport.forcedKind = options.collectionKind
        // `-BitRenderBefore YES`: a check's or a bench's baseline run (tools/README.md).
        BitTextView.rendersAsBefore = UserDefaults.standard.bool(forKey: "BitRenderBefore")
    }
}
