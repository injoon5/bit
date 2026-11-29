import AppKit
// NSTextTable under TextKit 2 on macOS 27: does the view fall back to TextKit 1?
let app = NSApplication.shared
var switched = 0
let window = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
let tv = NSTextView(usingTextLayoutManager: true)
tv.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
window.contentView = tv
window.orderFrontRegardless()
NotificationCenter.default.addObserver(forName: NSTextView.willSwitchToNSLayoutManagerNotification, object: tv, queue: nil) { _ in switched += 1 }
print("before: textLayoutManager \(tv.textLayoutManager != nil)")
let table = NSTextTable(); table.numberOfColumns = 2
let s = NSMutableAttributedString()
for (r, row) in [["Name", "Qty"], ["Apple", "3"]].enumerated() {
    for (c, cell) in row.enumerated() {
        let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
        block.setBorderColor(.gray); block.setWidth(1, type: .absoluteValueType, for: .border)
        block.setWidth(4, type: .absoluteValueType, for: .padding)
        let p = NSMutableParagraphStyle(); p.textBlocks = [block]
        s.append(NSAttributedString(string: cell + "\n", attributes: [.paragraphStyle: p, .font: NSFont.systemFont(ofSize: 14)]))
    }
}
tv.textStorage!.setAttributedString(s)
if let tlm = tv.textLayoutManager { tlm.ensureLayout(for: tlm.documentRange) }
tv.display()
print("after setting a table: textLayoutManager \(tv.textLayoutManager != nil), switch notifications \(switched)")
// Edit a cell like a user would.
tv.setSelectedRange(NSRange(location: 0, length: 0))
tv.insertText("Fruit ", replacementRange: NSRange(location: 0, length: 0))
print("after an edit: textLayoutManager \(tv.textLayoutManager != nil), switch notifications \(switched), text \(tv.string.debugDescription)")
if let tlm = tv.textLayoutManager {
    var frags: [String] = []
    tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { f in frags.append("\(type(of: f)) \(f.layoutFragmentFrame.integral)"); return true }
    print(frags.joined(separator: "\n"))
}

RunLoop.main.run(until: Date().addingTimeInterval(0.5))
let rep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds)!
tv.cacheDisplay(in: tv.bounds, to: rep)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "table-mac.png"))
print("final: textLayoutManager \(tv.textLayoutManager != nil), switch notifications \(switched)")
