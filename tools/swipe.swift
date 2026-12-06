// A trackpad swipe against a running bit: scroll events
// with phases, then momentum, at a point over that process's own window.
// usage: swipe <pid> <x> <y> <dx> <dy> [steps [dx2 dy2 steps2]]
// x, y: global display coordinates (top left origin);
// dx, dy: pixels per event (negative dy scrolls down the page, as a finger moving up).
// dx2 dy2 steps2: a second stretch of the same gesture (a swipe that turns), its momentum
// from the second stretch.
// It stops unless the topmost window under the point is that process's, so
// nothing reaches another app.
import AppKit
if ["-h", "--help"].contains(CommandLine.arguments.dropFirst().first ?? "") { print(((try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? "").split(separator: "\n").prefix { $0.hasPrefix("//") }.map { $0.dropFirst(3) }.joined(separator: "\n")); exit(0) }

let args = CommandLine.arguments
guard args.count >= 6, let pid = pid_t(args[1]), let x = Double(args[2]), let y = Double(args[3]),
      let dx = Int32(args[4]), let dy = Int32(args[5]) else {
    FileHandle.standardError.write(Data("usage: swipe <pid> <x> <y> <dx> <dy> [steps]\n".utf8))
    exit(2)
}
let steps = args.count > 6 ? Int(args[6]) ?? 24 : 24
let turn: (dx: Int32, dy: Int32, steps: Int)? = args.count > 9
    ? Int32(args[7]).flatMap { dx2 in Int32(args[8]).flatMap { dy2 in Int(args[9]).map { (dx2, dy2, $0) } } } : nil
let point = CGPoint(x: x, y: y)

func bringToFront() -> Bool {
    for _ in 0..<20 {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return true }
        NSRunningApplication(processIdentifier: pid)?.activate(from: NSRunningApplication.current)
        usleep(100_000)
    }
    return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
}

/// The owner of the topmost normal window under `point`.
func ownerUnder(_ point: CGPoint) -> pid_t? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
    for w in list {
        // Normal and floating windows (`-BitShow sideways` floats its window above the others).
        guard let layer = w[kCGWindowLayer as String] as? Int, (0...3).contains(layer),
              let b = w[kCGWindowBounds as String] as? [String: CGFloat],
              CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(point) else { continue }
        return w[kCGWindowOwnerPID as String] as? pid_t
    }
    return nil
}

// Scroll events go to the window under the pointer, frontmost or not (macOS may refuse to
// bring a background-launched app forward): what matters is whose window is there.
_ = bringToFront()
usleep(200_000)
guard ownerUnder(point) == pid else { print("the window under the point isn't \(pid)'s (it's \(ownerUnder(point).map(String.init) ?? "nobody")'s)"); exit(1) }

let src = CGEventSource(stateID: .hidSystemState)
CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(50_000)

func post(_ dx: Int32, _ dy: Int32, phase: Int64, momentum: Int64) {
    guard let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
    e.location = point
    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    e.post(tap: .cghidEventTap)
}

// CGScrollPhase: began 1, changed 2, ended 4, may begin 128; CGMomentumScrollPhase: begin 1, continue 2, end 3.
post(0, 0, phase: 128, momentum: 0)
usleep(16_000)
post(dx, dy, phase: 1, momentum: 0)
for _ in 0..<steps {
    usleep(8_000)
    post(dx, dy, phase: 2, momentum: 0)
}
if let turn {
    for _ in 0..<turn.steps {
        usleep(8_000)
        post(turn.dx, turn.dy, phase: 2, momentum: 0)
    }
}
usleep(8_000)
post(0, 0, phase: 4, momentum: 0)
let (ldx, ldy) = turn.map { ($0.dx, $0.dy) } ?? (dx, dy)
var mx = Double(ldx), my = Double(ldy)
post(ldx, ldy, phase: 0, momentum: 1)
for _ in 0..<30 {
    usleep(8_000)
    mx *= 0.9
    my *= 0.9
    post(Int32(mx.rounded()), Int32(my.rounded()), phase: 0, momentum: 2)
}
post(0, 0, phase: 0, momentum: 3)
print("swiped \(dx) \(dy)" + (turn.map { " then \($0.dx) \($0.dy)" } ?? "") + " at \(Int(x)) \(Int(y))")
