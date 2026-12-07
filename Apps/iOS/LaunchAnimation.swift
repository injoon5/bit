import UIKit

/// The cold-launch moment: the mark the launch screen shows (a caret in front of a ring,
/// the b) blinks its caret once like a text cursor, the ring settles, and the mark dissolves
/// into the first screen. 0.62 s in all, in a window of its own that takes no touches, so the
/// app under it is usable from the first frame.
///
/// Geometry is the b of `Branding/src/_shared/marks.js` (400 x 608 units) at 1/8, centred on
/// the screen, where the launch screen's `LaunchMark` image sits.
enum LaunchAnimation {
    /// Once per process: a scene that reconnects later is not a cold launch.
    private static var played = false
    private static var overlay: UIWindow?

    /// Seconds from the first frame.
    private enum Time {
        static let blinkOff = 0.08      // the caret starts to fade
        static let blinkOn = 0.26       // and comes back; the ring springs to its size
        static let leave = 0.40         // the mark and its ground dissolve
        static let end = 0.62
    }

    /// Plays over `window`'s scene on the first connection of the process. Not with test data
    /// (`-BitFixture`), a bench or a `-BitShow` hook: those need the app at once.
    static func play(over window: UIWindow) {
        guard !played else { return }
        played = true
        let options = LaunchOptions.current
        guard options.fixture == nil, options.bench.isEmpty, options.show == nil,
              let scene = window.windowScene, scene.activationState != .background else { return }

        let overlay = UIWindow(windowScene: scene)
        overlay.windowLevel = .normal + 1
        overlay.isUserInteractionEnabled = false
        overlay.backgroundColor = .clear
        overlay.overrideUserInterfaceStyle = window.overrideUserInterfaceStyle
        let host = Host()
        overlay.rootViewController = host
        overlay.isHidden = false
        self.overlay = overlay

        // The launch screen stays up until the scene is active: the clock starts there.
        if scene.activationState == .foregroundActive {
            start(host)
        } else {
            Task { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: UIScene.didActivateNotification, object: scene).map({ _ in () }) { break }
                start(host)
            }
        }
    }

    /// The scene is active before its first frame is on the glass, and the first screen is
    /// still being built on the main thread. The second display tick after that is the first
    /// moment the mark is seen as ours, not the launch screen's.
    private static func start(_ host: Host) {
        let ticks = Ticks { run(host) }
        ticks.link = CADisplayLink(target: ticks, selector: #selector(Ticks.tick))
        ticks.link?.add(to: .main, forMode: .common)
    }

    private final class Ticks: NSObject {
        var link: CADisplayLink?
        private var left = 2
        private let then: () -> Void
        init(then: @escaping () -> Void) { self.then = then }
        @objc func tick() {
            left -= 1
            guard left == 0 else { return }
            link?.invalidate()
            link = nil
            then()
        }
    }

    private static func run(_ host: Host) {
        host.markView.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + Time.end + 0.05) {
            overlay?.isHidden = true
            overlay = nil
        }
    }

    /// The overlay's root: it follows the app's status bar and rotation, and draws nothing itself.
    private final class Host: UIViewController {
        let markView = MarkView()
        override func loadView() { view = markView }
        override var prefersHomeIndicatorAutoHidden: Bool { false }
    }

    private final class MarkView: UIView {
        /// 400 x 608 units at 1/8.
        private static let size = CGSize(width: 50, height: 76)
        private let ground = CALayer()
        private let mark = CALayer()
        private let ring = CAShapeLayer()
        private let caret = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            layer.addSublayer(ground)
            layer.addSublayer(mark)
            mark.bounds = CGRect(origin: .zero, size: Self.size)

            // The ring: centre (200, 376), radii 200 and 88. Whole, so the mark reads o while
            // the caret is off and b when it returns.
            let u = Self.size.width / 400
            let centre = CGPoint(x: 200 * u, y: 376 * u)
            ring.bounds = CGRect(x: 0, y: 0, width: 400 * u, height: 400 * u)
            ring.position = centre
            let path = UIBezierPath(ovalIn: ring.bounds)
            path.append(UIBezierPath(ovalIn: ring.bounds.insetBy(dx: 112 * u, dy: 112 * u)))
            ring.path = path.cgPath
            ring.fillRule = .evenOdd
            mark.addSublayer(ring)

            // The caret: 112 x 608, a capsule, in front.
            let stem = CGRect(x: 0, y: 0, width: 112 * u, height: 608 * u)
            caret.frame = stem
            caret.path = UIBezierPath(roundedRect: stem, cornerRadius: 56 * u).cgPath
            mark.addSublayer(caret)
            colour()
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: MarkView, _) in view.colour() }
        }

        @MainActor required init?(coder: NSCoder) { fatalError() }

        private func colour() {
            let dark = traitCollection.userInterfaceStyle == .dark
            ground.backgroundColor = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
            // Ink and vermilion (the icon's colours); snow and the lighter vermilion on dark.
            ring.fillColor = (dark ? UIColor(red: 0xF0 / 255, green: 0xF0 / 255, blue: 0xF2 / 255, alpha: 1)
                                   : UIColor(red: 0x1B / 255, green: 0x1B / 255, blue: 0x1F / 255, alpha: 1)).cgColor
            caret.fillColor = (dark ? UIColor(red: 0xFF / 255, green: 0x5A / 255, blue: 0x2B / 255, alpha: 1)
                                    : UIColor(red: 0xF5 / 255, green: 0x3B / 255, blue: 0x12 / 255, alpha: 1)).cgColor
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ground.frame = bounds
            // The screen's centre, on whole pixels, as the launch image is placed.
            let scale = max(traitCollection.displayScale, 1)
            let origin = CGPoint(x: ((bounds.width - Self.size.width) / 2 * scale).rounded() / scale,
                                 y: ((bounds.height - Self.size.height) / 2 * scale).rounded() / scale)
            mark.position = CGPoint(x: origin.x + Self.size.width / 2, y: origin.y + Self.size.height / 2)
            CATransaction.commit()
        }

        /// Every step is a Core Animation timeline from now: the render server plays it even
        /// while the main thread builds the first screen.
        func run() {
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            // 1. One blink of the caret, with the soft edges of the system's cursor.
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 0, 0, 1]
            blink.keyTimes = [0, 0.39, 0.61, 1]
            blink.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeOut)]
            blink.beginTime = now + Time.blinkOff
            blink.duration = Time.blinkOn + 0.07 - Time.blinkOff
            caret.add(blink, forKey: "blink")

            // 2. The ring eases in a little while the caret is off, and springs back as it returns.
            let ease = CABasicAnimation(keyPath: "transform.scale")
            ease.fromValue = 1
            ease.toValue = 0.92
            ease.beginTime = now + Time.blinkOff
            ease.duration = Time.blinkOn - Time.blinkOff
            ease.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ease.fillMode = .forwards
            ease.isRemovedOnCompletion = false
            ring.add(ease, forKey: "ease")
            let settle = CASpringAnimation(perceptualDuration: 0.28, bounce: 0.35)
            settle.keyPath = "transform.scale"
            settle.fromValue = 0.92
            settle.toValue = 1
            settle.beginTime = now + Time.blinkOn
            settle.fillMode = .forwards
            settle.isRemovedOnCompletion = false
            ring.add(settle, forKey: "settle")

            // 3. The hand-off: the mark comes forward and fades, and its ground with it.
            let out = Time.end - Time.leave
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.beginTime = now + Time.leave
            fade.duration = out
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.fillMode = .backwards
            ground.opacity = 0
            ground.add(fade, forKey: "fade")

            let markFade = fade.copy() as! CABasicAnimation
            markFade.duration = out * 0.8
            markFade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            mark.opacity = 0
            mark.add(markFade, forKey: "fade")
            let forward = CABasicAnimation(keyPath: "transform.scale")
            forward.fromValue = 1
            forward.toValue = 1.12
            forward.beginTime = now + Time.leave
            forward.duration = out
            forward.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.6, 1)
            forward.fillMode = .both
            forward.isRemovedOnCompletion = false
            mark.add(forward, forKey: "forward")

            CATransaction.commit()
        }
    }
}
