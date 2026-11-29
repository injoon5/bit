// shot <out.png> [window-title|-] [pad]
// Screenshots bit's windows only (ScreenCaptureKit, filtered to bit's own
// windows): the main window (or the one titled `window-title`) plus every
// bit window over it — popovers, child panels. Other apps' windows never
// appear, even if they overlap. Needs Screen Recording for the terminal.
import AppKit
import ScreenCaptureKit

let args = CommandLine.arguments
let out = args[1]
let title = args.count > 2 ? args[2] : "-"
let pad = args.count > 3 ? Double(args[3]) ?? 0 : 0

let sem = DispatchSemaphore(value: 0)
Task {
    defer { sem.signal() }
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let mine = content.windows.filter { $0.owningApplication?.applicationName == "bit" && $0.isOnScreen }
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
