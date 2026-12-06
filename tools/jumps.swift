// jumps <pid>: ⌘↓ / ⌘↑ with real key events against a running bit; checks the caret stays visible.
import AppKit
import ApplicationServices
if ["-h", "--help"].contains(CommandLine.arguments.dropFirst().first ?? "") { print(((try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? "").split(separator: "\n").prefix { $0.hasPrefix("//") }.map { $0.dropFirst(3) }.joined(separator: "\n")); exit(0) }
let pid = pid_t(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(pid)
func attr<T>(_ e: AXUIElement, _ n: String) -> T? { var v: CFTypeRef?; guard AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success else { return nil }; return v as? T }
func find(_ e: AXUIElement, _ d: Int = 0) -> AXUIElement? {
    if (attr(e, kAXRoleAttribute) as String?) == kAXTextAreaRole { return e }
    guard d < 14, let k: [AXUIElement] = attr(e, kAXChildrenAttribute) else { return nil }
    for c in k { if let f = find(c, d + 1) { return f } }; return nil
}
func range(_ v: AnyObject?) -> CFRange { var r = CFRange(); AXValueGetValue(v as! AXValue, .cfRange, &r); return r }
let src = CGEventSource(stateID: .hidSystemState)
func chord(_ code: CGKeyCode, _ flags: CGEventFlags) {
    for (k, down) in [(CGKeyCode(55), true), (code, true), (code, false), (CGKeyCode(55), false)] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: down)!
        e.flags = (k == 55 && !down) ? [] : flags
        e.post(tap: .cghidEventTap); usleep(40_000)
    }
}
AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue); usleep(500_000)
let ta = find(app)!
let len = (attr(ta, kAXNumberOfCharactersAttribute) as Int?) ?? 0
// focus: click the title
var r = CFRange(location: 3, length: 1); var v: CFTypeRef?; var b = CGRect.zero
AXUIElementCopyParameterizedAttributeValue(ta, kAXBoundsForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &r)!, &v)
AXValueGetValue(v as! AXValue, .cgRect, &b)
for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: CGPoint(x: b.midX, y: b.midY), mouseButton: .left)!.post(tap: .cghidEventTap); usleep(40_000) }
usleep(300_000)
chord(125, .maskCommand)  // ⌘↓
usleep(700_000)
let sel = range(attr(ta, kAXSelectedTextRangeAttribute) as AnyObject?)
let vis = range(attr(ta, kAXVisibleCharacterRangeAttribute) as AnyObject?)
print("⌘↓ caret", sel.location, "of", len, "visible", vis.location, "...", vis.location + vis.length, "caretVisible", sel.location >= vis.location && sel.location <= vis.location + vis.length)
chord(126, .maskCommand)  // ⌘↑
usleep(700_000)
let sel2 = range(attr(ta, kAXSelectedTextRangeAttribute) as AnyObject?)
let vis2 = range(attr(ta, kAXVisibleCharacterRangeAttribute) as AnyObject?)
print("⌘↑ caret", sel2.location, "visible", vis2.location, "...", vis2.location + vis2.length, "caretVisible", sel2.location >= vis2.location && sel2.location <= vis2.location + vis2.length)
