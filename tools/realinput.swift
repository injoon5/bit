// Real input against a running bit (HID-level CGEvents, AX to place/read the caret).
// usage: realinput <ime|clicks> <pid>
// Run the app with -BitInputSource com.apple.inputmethod.Korean.2SetKorean. Needs Accessibility;
// HID events go to the frontmost app, so it brings bit to the front first and stops if it can't.
import AppKit
import ApplicationServices
import Carbon
if ["-h", "--help"].contains(CommandLine.arguments.dropFirst().first ?? "") { print(((try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? "").split(separator: "\n").prefix { $0.hasPrefix("//") }.map { $0.dropFirst(3) }.joined(separator: "\n")); exit(0) }

let mode = CommandLine.arguments[1]
let pid = pid_t(CommandLine.arguments[2])!
let app = AXUIElementCreateApplication(pid)

func attr<T>(_ e: AXUIElement, _ name: String) -> T? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
    return v as? T
}
func param<T>(_ e: AXUIElement, _ name: String, _ arg: CFTypeRef) -> T? {
    var v: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(e, name as CFString, arg, &v) == .success else { return nil }
    return v as? T
}
func findTextArea(_ e: AXUIElement, depth: Int = 0) -> AXUIElement? {
    if (attr(e, kAXRoleAttribute) as String?) == kAXTextAreaRole { return e }
    guard depth < 14, let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) else { return nil }
    for k in kids { if let f = findTextArea(k, depth: depth + 1) { return f } }
    return nil
}
func rangeValue(_ r: CFRange) -> AXValue { var r = r; return AXValueCreate(.cfRange, &r)! }
func cfRange(_ v: AnyObject?) -> CFRange? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var r = CFRange(); AXValueGetValue(v as! AXValue, .cfRange, &r); return r
}
func cgRect(_ v: AnyObject?) -> CGRect? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var r = CGRect.zero; AXValueGetValue(v as! AXValue, .cgRect, &r); return r
}
func selected(_ ta: AXUIElement) -> CFRange? { cfRange(attr(ta, kAXSelectedTextRangeAttribute) as AnyObject?) }
func setSelected(_ ta: AXUIElement, _ loc: Int) {
    AXUIElementSetAttributeValue(ta, kAXSelectedTextRangeAttribute as CFString, rangeValue(CFRange(location: loc, length: 0)))
}
func text(_ ta: AXUIElement) -> String { attr(ta, kAXValueAttribute) ?? "" }
let src = CGEventSource(stateID: .hidSystemState)
func key(_ code: CGKeyCode) {
    let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)!
    down.flags = []
    down.post(tap: .cghidEventTap)
    usleep(25_000)
    let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)!
    up.flags = []
    up.post(tap: .cghidEventTap)
    usleep(45_000)
}
let codes: [Character: CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"o":31,"u":32,"i":34,"p":35,"l":37,"j":38,"k":40,"n":45,"m":46," ":49]
func type(_ s: String) { for c in s { key(codes[c]!) } }

func bringToFront() -> Bool {
    for _ in 0..<20 {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return true }
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        NSRunningApplication(processIdentifier: pid)?.activate(from: NSRunningApplication.current)
        usleep(200_000)
    }
    return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
}
guard bringToFront() else { print("could not bring bit to the front"); exit(1) }
guard let ta = findTextArea(app) else { print("no text area"); exit(1) }
AXUIElementSetAttributeValue(ta, kAXFocusedAttribute as CFString, kCFBooleanTrue)
usleep(300_000)

if mode == "ime" {
    // (needle placed before/after, keys, expected inserted text)
    let scenarios: [(String, String, Bool, String, String)] = [
        ("after closing **", "**quiet**", true, "gksrmf", "한글"),
        ("inside bold", "**qu", true, "gksrmf", "한글"),
        ("before [[", "[[Craft", false, "gksrmf", "한글"),
        ("after ]] (hidden |p:id)", "]] when", false, " gksrmf", " 한글"),
        ("after @date", "2026-11-29", true, " dkssud", " 안녕"),
        ("task start", "- [ ] 마지막", true, "gksrmf", "한글"),
        ("heading start (hanging ##)", "## What", true, "gksrmf", "한글"),
        ("inside *italic*", "*조용", true, "gk", "하"),
    ]
    var report: [[String: Any]] = []
    for (name, needle, after, keys, expected) in scenarios {
        let before = text(ta) as NSString
        var r = before.range(of: needle)
        guard r.location != NSNotFound else { report.append(["scenario": name, "error": "needle missing"]); continue }
        // A task/heading needle: place the caret where content starts.
        if needle.hasPrefix("- [ ] ") { r = NSRange(location: r.location + 6, length: 0) }
        else if needle.hasPrefix("## ") { r = NSRange(location: r.location + 3, length: 0) }
        else if needle.hasPrefix("]] ") { r = NSRange(location: r.location + 2, length: 0) }
        let at = after && r.length > 0 ? NSMaxRange(r) : r.location
        guard bringToFront() else { report.append(["scenario": name, "error": "not frontmost"]); continue }
        // A real click into the text makes it first responder; then place the caret exactly.
        if let b = cgRect(param(ta, kAXBoundsForRangeParameterizedAttribute, rangeValue(CFRange(location: 3, length: 1)))) {  // the title: never a link
            for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: CGPoint(x: b.midX, y: b.midY), mouseButton: .left)!.post(tap: .cghidEventTap)
                usleep(40_000)
            }
            usleep(200_000)
        }
        setSelected(ta, at)
        usleep(250_000)
        type(keys)
        key(49 /* space commits */); usleep(150_000)
        key(51 /* delete the space */); usleep(300_000)
        let now = text(ta) as NSString
        let got = now.length >= at + (expected as NSString).length ? now.substring(with: NSRange(location: at, length: (expected as NSString).length)) : ""
        let ok = got == expected && now.length == before.length + (expected as NSString).length
        report.append(["scenario": name, "expected": expected, "got": got, "ok": ok])
        // Put the original text back (through AX: no shortcuts, no modifier state).
        AXUIElementSetAttributeValue(ta, kAXValueAttribute as CFString, before as CFString)
        usleep(400_000)
    }
    let data = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
} else {
    // Real clicks deep in the long note: click a quarter into a visible
    // character and expect the caret right before it.
    guard let scrollArea: AXUIElement = attr(ta, kAXParentAttribute),
          let bar: AXUIElement = attr(scrollArea, kAXVerticalScrollBarAttribute) ?? {
              // the text view sits in a container inside the scroll area
              var p: AXUIElement? = scrollArea
              for _ in 0..<3 { if let b: AXUIElement = attr(p!, kAXVerticalScrollBarAttribute) { return b }; p = attr(p!, kAXParentAttribute) }
              return nil }() else { print("no scroll bar"); exit(1) }
    let full = text(ta) as NSString
    // The window's content area, minus the toolbar band and the bottom edge (AX: top-left origin).
    guard let win: AXUIElement = attr(app, kAXFocusedWindowAttribute) ?? (attr(app, kAXWindowsAttribute) as [AXUIElement]?)?.first,
          let posV: AnyObject = attr(win, kAXPositionAttribute), let sizeV: AnyObject = attr(win, kAXSizeAttribute) else { print("no window"); exit(1) }
    var wp = CGPoint.zero, ws = CGSize.zero
    AXValueGetValue(posV as! AXValue, .cgPoint, &wp); AXValueGetValue(sizeV as! AXValue, .cgSize, &ws)
    let safe = CGRect(x: wp.x, y: wp.y + 90, width: ws.width, height: ws.height - 90 - 50)
    var results: [[String: Any]] = []
    var rng = SystemRandomNumberGenerator()
    for fraction in [0.5, 0.9, 0.99] {
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, fraction as CFNumber)
        usleep(700_000)
        guard let visible = cfRange(attr(ta, kAXVisibleCharacterRangeAttribute) as AnyObject?) else { continue }
        var exact = 0, tested = 0, worst = 0
        var misses: [String] = []
        for _ in 0..<24 {
            // Sentinel first (a click that doesn't land leaves 0), then measure:
            // moving the caret can rewrap the line it leaves.
            setSelected(ta, 0)
            usleep(150_000)
            let i = visible.location + Int.random(in: 20..<max(21, visible.length - 20), using: &rng)
            let ch = full.substring(with: NSRange(location: i, length: 1))
            guard ch.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                  let b = cgRect(param(ta, kAXBoundsForRangeParameterizedAttribute, rangeValue(CFRange(location: i, length: 1)))),
                  b.width > 3, safe.contains(b) else { continue }
            // No clicks on links or checkboxes (they navigate / toggle).
            if let s: NSAttributedString = param(ta, kAXAttributedStringForRangeParameterizedAttribute, rangeValue(CFRange(location: i, length: 1))),
               s.attribute(NSAttributedString.Key("AXLink"), at: 0, effectiveRange: nil) != nil { continue }
            let point = CGPoint(x: b.minX + b.width * 0.25, y: b.midY)

            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!.post(tap: .cghidEventTap)
                usleep(40_000)
            }
            usleep(250_000)
            guard let sel = selected(ta) else { continue }
            tested += 1
            if sel.location == 0 { tested -= 1; misses.append("no hit at \(Int(point.x)),\(Int(point.y))"); continue }
            if sel.location == i { exact += 1 } else {
                worst = max(worst, abs(sel.location - i))
                misses.append("want \(i) '\(ch)' got \(sel.location)")
            }
        }
        results.append(["depth": "\(Int(fraction * 100))%", "tested": tested, "exact": exact, "worstChars": worst, "misses": Array(misses.prefix(4))])
    }
    let data = try! JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}
