import ApplicationServices
let app = AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!)
func attr<T>(_ e: AXUIElement, _ n: String) -> T? { var v: CFTypeRef?; guard AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success else { return nil }; return v as? T }
func walk(_ e: AXUIElement, _ d: Int) {
    let role: String = attr(e, kAXRoleAttribute) ?? "?"
    let val: String = (attr(e, kAXValueAttribute) as String?).map { String($0.prefix(40)).replacingOccurrences(of: "\n", with: "⏎") } ?? ""
    let title: String = attr(e, kAXTitleAttribute) ?? attr(e, kAXDescriptionAttribute) ?? ""
    if d < 9 { print(String(repeating: "  ", count: d) + role + " " + title + " " + val) }
    guard d < 9, let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) else { return }
    for k in kids.prefix(12) { walk(k, d + 1) }
}
walk(app, 0)
