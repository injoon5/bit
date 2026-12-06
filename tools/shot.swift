// shot <pid> <out.png> [window-title|-] [pad]
// Screenshots the windows of one bit process only (ScreenCaptureKit,
// filtered to that process id): its main window (or the one titled
// `window-title`) plus every window of it over that one — popovers, child
// panels. Other apps' windows, and any other bit (say, the one with your
// notes), never appear, even if they overlap. Needs Screen Recording.
import AppKit
import ScreenCaptureKit
if ["-h", "--help"].contains(CommandLine.arguments.dropFirst().first ?? "") { print(((try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? "").split(separator: "\n").prefix { $0.hasPrefix("//") }.map { $0.dropFirst(3) }.joined(separator: "\n")); exit(0) }

let args = CommandLine.arguments
guard args.count > 2, let pid = pid_t(args[1]), pid > 0 else {
    FileHandle.standardError.write(Data("usage: shot <pid> <out.png> [window-title|-] [pad]\n".utf8))
    exit(2)
}
let out = args[2]
let title = args.count > 3 ? args[3] : "-"
let pad = args.count > 4 ? Double(args[4]) ?? 0 : 0

let sem = DispatchSemaphore(value: 0)
Task {
    defer { sem.signal() }
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let mine = content.windows.filter { $0.owningApplication?.processID == pid && $0.isOnScreen }
        let anchors = mine.filter { $0.windowLayer == 0 && $0.frame.height > 200 && (title == "-" || $0.title == title) }
        guard let anchor = anchors.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
              let display = content.displays.first(where: { $0.frame.intersects(anchor.frame) }) ?? content.displays.first else {
            print("no window"); return
        }
        let rect = anchor.frame.insetBy(dx: -pad, dy: -pad)
        let filter = SCContentFilter(display: display, including: mine.filter { $0.frame.intersects(rect) })
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.sourceRect = CGRect(x: rect.minX - display.frame.minX, y: rect.minY - display.frame.minY, width: rect.width, height: rect.height)
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.showsCursor = false
        config.backgroundColor = .clear
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let rep = NSBitmapImageRep(cgImage: image)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        print(out)
    } catch { print("failed: \(error)") }
}
sem.wait()
