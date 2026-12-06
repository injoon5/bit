// axedit <pid> <find> <replace>
// Edits the text of bit's editor through Accessibility (the same path as
// typing: an undoable change, saved by the editor). Affects only bit's text
// view, never the frontmost app. Prints the epoch time of the edit.
import AppKit
import ApplicationServices
if ["-h", "--help"].contains(CommandLine.arguments.dropFirst().first ?? "") { print(((try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? "").split(separator: "\n").prefix { $0.hasPrefix("//") }.map { $0.dropFirst(3) }.joined(separator: "\n")); exit(0) }

let pid = pid_t(CommandLine.arguments[1])!
let find = CommandLine.arguments[2], replace = CommandLine.arguments[3]
let app = AXUIElementCreateApplication(pid)
func attr<T>(_ e: AXUIElement, _ n: String) -> T? { var v: CFTypeRef?; guard AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success else { return nil }; return v as? T }
func find(_ e: AXUIElement, _ d: Int = 0) -> AXUIElement? {
    if (attr(e, kAXRoleAttribute) as String?) == kAXTextAreaRole { return e }
    guard d < 14, let k: [AXUIElement] = attr(e, kAXChildrenAttribute) else { return nil }
    for c in k { if let f = find(c, d + 1) { return f } }
    return nil
}
guard let ta = find(app), let text: String = attr(ta, kAXValueAttribute) else { print("no text area"); exit(1) }
let ns = text as NSString
// An empty <find> means "the end of the text" (append).
let r = find.isEmpty ? NSRange(location: ns.length, length: 0) : ns.range(of: find)
guard r.location != NSNotFound else { print("not found: \(find)"); exit(1) }
// Select the needle, then replace the selection (AXSelectedText): a normal edit.
var range = CFRange(location: r.location, length: r.length)
AXUIElementSetAttributeValue(ta, kAXSelectedTextRangeAttribute as CFString, AXValueCreate(.cfRange, &range)!)
let err = AXUIElementSetAttributeValue(ta, kAXSelectedTextAttribute as CFString, replace as CFString)
print(String(format: "%.3f", Date().timeIntervalSince1970), err == .success ? "edited" : "failed \(err.rawValue)")
