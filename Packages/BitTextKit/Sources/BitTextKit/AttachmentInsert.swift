import Foundation
import BitKit

/// Where pasted or dropped attachments go (M3): each on its own line, after
/// the caret's line when that line has text, so a gallery is just consecutive lines.
enum AttachmentInsert {
    static func edit(lines: [String], text: NSString, document: MarkdownDocument, caret: Int) -> TextEdit {
        let block = lines.joined(separator: "\n")
        guard !document.lines.isEmpty else { return TextEdit(range: 0..<0, replacement: block, selection: 0..<0) }
        let line = document.lines[document.lineIndex(containing: caret)]
        let lineText = text.substring(with: NSRange(location: line.start, length: line.length))
        // An empty line, or one that is only a list, task or quote marker
        // (`/image` on a fresh task line), becomes the attachments.
        let bare = lineText.range(of: #"^\s*([-*+] (\[[ xX]\] ?)?|\d+[.)] |> ?)?\s*$"#, options: .regularExpression) != nil
        if bare, !line.style.isTitle {
            let end = line.start + (block as NSString).length
            return TextEdit(range: line.start..<line.end, replacement: block, selection: end..<end)
        }
        let insert = "\n" + block
        let end = line.end + (insert as NSString).length
        return TextEdit(range: line.end..<line.end, replacement: insert, selection: end..<end)
    }
}
