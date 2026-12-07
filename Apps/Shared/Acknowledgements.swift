import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Acknowledgements: ThirdPartyNotices.txt (tools/notices.sh), the license of every
/// font, Swift package and Rust crate the app ships, as plain selectable text.
/// Mac: bit ▸ Acknowledgements, below About bit. iPhone: the last row of Settings.
enum Acknowledgements {
    static let title = "Acknowledgements"

    static var text: String {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }
}

#if os(iOS)
/// Settings ▸ Acknowledgements: a read-only text view (TextKit 2 lays out only what's on screen).
struct AcknowledgementsView: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        view.textColor = .label
        view.text = Acknowledgements.text
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}
}
#endif

#if os(macOS)
/// bit ▸ Acknowledgements: a window with the notices in a read-only text view.
final class AcknowledgementsWindowController: NSWindowController {
    static let shared = AcknowledgementsWindowController()

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = Acknowledgements.title
        window.minSize = NSSize(width: 400, height: 300)
        window.isReleasedWhenClosed = false
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            text.textColor = .textColor
            text.textContainerInset = NSSize(width: 8, height: 8)
            text.string = Acknowledgements.text
        }
        window.contentView = scroll
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
#endif
