import AppKit
import BitKit
import BitTextKit

final class EditorViewController: NSViewController, NSMenuItemValidation {

    let textView = BitTextView(theme: .mac)
    let scrollView = NSScrollView()

    override func loadView() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.documentView = textView
        textView.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        view = scrollView
    }

    func load(_ text: String) {
        _ = view
        textView.load(text)
        textView.scrollToBeginningOfDocument(nil)
        view.window?.makeFirstResponder(textView)
    }

    /// Puts the caret right after the first occurrence of `needle` (for screenshots).
    func placeCaret(after needle: String) {
        let r = (textView.string as NSString).range(of: needle)
        guard r.location != NSNotFound else { return }
        view.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: NSMaxRange(r), length: 0))
    }

    func setFont(_ font: PageFont) {
        var theme = textView.engine.theme
        theme.font = font
        textView.engine.theme = theme
        textView.typingAttributes = textView.engine.typingAttributes(at: textView.selectedRange().location)
    }

    @objc func useSFPro(_ sender: Any?) { setFont(.sfPro) }
    @objc func useNewYork(_ sender: Any?) { setFont(.newYork) }

    @objc func setPageWidth(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let width = PageWidth(rawValue: raw) else { return }
        var theme = textView.engine.theme
        theme.width = width
        textView.engine.theme = theme
        textView.updateColumnInsets()
    }

    @objc func exportPDF(_ sender: Any?) {
        PDFExport.run(markdown: textView.string, font: textView.engine.theme.font, from: view.window)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let theme = textView.engine.theme
        switch item.action {
        case #selector(useSFPro(_:)): item.state = theme.font == .sfPro ? .on : .off
        case #selector(useNewYork(_:)): item.state = theme.font == .newYork ? .on : .off
        case #selector(setPageWidth(_:)): item.state = (item.representedObject as? String) == theme.width.rawValue ? .on : .off
        default: break
        }
        return true
    }
}
