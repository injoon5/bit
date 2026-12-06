#if DEBUG && targetEnvironment(simulator)
import UIKit

/// A screen with drawing that relayout alone doesn't redo (a cache, a snapshot)
/// can conform to this, in a `#if DEBUG` extension, to redo it after a hot reload.
protocol HotReloadable { func hotReload() }

/// Simulator hot reload (tools/hotreload): after the injected InjectionLite
/// dylib patches new code in, re-lay out and redraw every visible screen, and
/// show the reload time or the compile error in a pill at the top. Inert unless
/// tools/hotreload/run.sh launched the app; nothing is linked into the app for it.
enum HotReload {
    static func install() {
        guard ProcessInfo.processInfo.environment["BIT_HOTRELOAD"] == "1" else { return }
        // queue nil: InjectionLite posts on the main thread, so this runs before
        // the shim logs "reloaded" (it logs from a later main-queue turn).
        NotificationCenter.default.addObserver(forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"), object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { refresh() }
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("BitHotReloadEvent"), object: nil, queue: nil) { note in
            let info = note.userInfo ?? [:]
            let kind = info["event"] as? String ?? "", file = info["file"] as? String ?? ""
            let ms = info["ms"] as? Int ?? 0, error = (info["errors"] as? [String])?.first ?? "failed"
            MainActor.assumeIsolated { Pill.show(kind: kind, file: file, ms: ms, error: error) }
        }
    }

    static func refresh() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where !window.isHidden && window !== Pill.window {
                if let root = window.rootViewController { refresh(root) }
                refresh(window)
                window.layoutIfNeeded()
            }
        }
    }

    private static func refresh(_ controller: UIViewController) {
        (controller as? HotReloadable)?.hotReload()
        controller.children.forEach(refresh)
        if let presented = controller.presentedViewController, presented.presentingViewController === controller {
            refresh(presented)
        }
    }

    private static func refresh(_ view: UIView) {
        (view as? HotReloadable)?.hotReload()
        if let text = view as? UITextView, let layout = text.textLayoutManager {
            layout.invalidateLayout(for: layout.documentRange)
        }
        (view as? UICollectionView)?.collectionViewLayout.invalidateLayout()
        view.setNeedsLayout()
        view.setNeedsDisplay()
        view.subviews.forEach(refresh)
    }

    /// The status pill: its own window over the status bar, never touchable.
    enum Pill {
        static var window: UIWindow?
        private static var label: UILabel?
        private static var hide: DispatchWorkItem?

        static func show(kind: String, file name: String, ms: Int, error: String) {
            let text: String, failed: Bool
            switch kind {
            case "compiling": (text, failed) = ("Compiling \(name)…", false)
            case "reloaded": (text, failed) = ("Reloaded \(name) · \(ms) ms", false)
            case "failed":
                (text, failed) = (error.replacingOccurrences(of: #"^.*/"#, with: "", options: .regularExpression), true)
            case "watching": (text, failed) = ("Hot reload on", false)
            default: return
            }
            guard let label = makeLabel() else { return }
            label.text = text
            label.superview?.backgroundColor = failed ? .systemRed : UIColor.label.withAlphaComponent(0.85)
            label.textColor = failed ? .white : .systemBackground
            window?.isHidden = false
            hide?.cancel()
            let work = DispatchWorkItem { window?.isHidden = true }
            hide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (failed ? 6 : kind == "compiling" ? 10 : 1.5), execute: work)
        }

        private static func makeLabel() -> UILabel? {
            if let label { return label }
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .statusBar + 1
            window.isUserInteractionEnabled = false
            window.rootViewController = UIViewController()
            window.rootViewController?.view.isUserInteractionEnabled = false
            let capsule = UIView()
            capsule.layer.cornerRadius = 14
            capsule.layer.cornerCurve = .continuous
            capsule.translatesAutoresizingMaskIntoConstraints = false
            let label = UILabel()
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            label.lineBreakMode = .byTruncatingMiddle
            label.translatesAutoresizingMaskIntoConstraints = false
            capsule.addSubview(label)
            let root = window.rootViewController!.view!
            root.addSubview(capsule)
            NSLayoutConstraint.activate([
                capsule.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 4),
                capsule.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                capsule.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -32),
                capsule.heightAnchor.constraint(equalToConstant: 28),
                label.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: 12),
                label.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -12),
                label.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            ])
            Self.window = window
            Self.label = label
            return label
        }
    }
}
#endif
