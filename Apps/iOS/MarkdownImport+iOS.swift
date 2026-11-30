import UIKit
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// Markdown files coming in on iPhone (M6-7): the Library's Import
/// Markdown… (the Files picker, several files) and `.md` files pasted or
/// dropped into a page (the text view's `callbacks.importMarkdownFiles`).
/// Each file becomes a page through the shared `MarkdownImport.run`
/// (front matter as properties).
@MainActor
final class MarkdownImportPicker: NSObject, UIDocumentPickerDelegate {
    private let parentId: String?
    private let done: ([Page]) -> Void
    private static var current: MarkdownImportPicker?

    private init(parentId: String?, done: @escaping ([Page]) -> Void) {
        self.parentId = parentId
        self.done = done
    }

    /// Import Markdown…: the Files picker; the pages go under `parentId` (nil: the top level).
    static func pick(from host: UIViewController, parentId: String? = nil, done: @escaping ([Page]) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: MarkdownImport.types, asCopy: true)
        picker.allowsMultipleSelection = true
        let session = MarkdownImportPicker(parentId: parentId, done: done)
        current = session
        picker.delegate = session
        host.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let parent = parentId, done = done
        Self.current = nil
        Task { @MainActor in done(await Self.importFiles(urls, parentId: parent)) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.current = nil }

    /// Pages from files, in order (a file that can't be read as text is skipped).
    static func importFiles(_ urls: [URL], parentId: String? = nil) async -> [Page] {
        let pages = await MarkdownImport.run(urls, parent: parentId).compactMap { App.store.page($0) }
        if !pages.isEmpty { Haptics.success() }
        return pages
    }
}
