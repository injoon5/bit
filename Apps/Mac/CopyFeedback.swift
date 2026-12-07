import AppKit
import Symbols

/// A page's share link as a control: the link itself, with a link glyph, in
/// a capsule. A click anywhere on it copies the link, and the capsule says
/// so: the glyph turns into a checkmark, the link slides out for "Copied",
/// and a tint sweeps across. A moment later it is the link again.
///
/// The link is what you came to this row for, so it is the control (before,
/// it was small gray text beside a Copy button that showed nothing).
final class LinkCapsule: NSControl {
    /// What the capsule shows (`bit-server.you.workers.dev/s/kyoto`).
    var link = "" {
        didSet {
            label.stringValue = link
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }
    /// Puts the link on the pasteboard.
    var onCopy: (() -> Void)?

    static let height: CGFloat = 24
    private let fill = CALayer()
    private let sweep = CAGradientLayer()
    private let clip = NSView()
    private let glyph = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let copied = NSTextField(labelWithString: "Copied")
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var showingCopied = false
    private var revert: DispatchWorkItem?
    private var tracking: NSTrackingArea?

    private static let linkSymbol = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
    private static let checkSymbol = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fill.cornerRadius = Self.height / 2
        fill.cornerCurve = .continuous
        fill.masksToBounds = true
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.opacity = 0
        fill.addSublayer(sweep)
        layer?.addSublayer(fill)
        glyph.image = Self.linkSymbol
        glyph.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        glyph.imageScaling = .scaleNone
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.lineBreakMode = .byTruncatingMiddle
        copied.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        copied.alphaValue = 0
        addSubview(glyph)
        addSubview(clip)
        clip.addSubview(label)
        clip.addSubview(copied)
        toolTip = "Copy Share Link"
        setAccessibilityLabel("Copy Share Link")
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 28 + ceil(label.attributedStringValue.size().width) + 14, height: Self.height)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        CATransaction.commit()
        glyph.frame = NSRect(x: 8, y: (bounds.height - 16) / 2, width: 16, height: 16)
        clip.frame = NSRect(x: 28, y: 0, width: max(0, bounds.width - 28 - 10), height: bounds.height)
        placeLabels()
    }

    /// The link in its place and "Copied" a line below, or the link a line up and "Copied" in its place.
    private func placeLabels() {
        let h = ceil(label.intrinsicContentSize.height)
        let rest = ((clip.bounds.height - h) / 2).rounded()
        let slide = clip.bounds.height * 0.7
        label.frame = NSRect(x: 0, y: showingCopied ? rest + slide : rest, width: clip.bounds.width, height: h)
        copied.frame = NSRect(x: 0, y: showingCopied ? rest : rest - slide, width: clip.bounds.width, height: h)
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor.controlAccentColor
            fill.backgroundColor = (showingCopied ? accent.withAlphaComponent(0.16)
                                    : hovered ? NSColor.tertiarySystemFill : NSColor.quaternarySystemFill).cgColor
            sweep.colors = [accent.withAlphaComponent(0).cgColor, accent.withAlphaComponent(0.32).cgColor, accent.withAlphaComponent(0).cgColor]
        }
        glyph.contentTintColor = showingCopied ? .controlAccentColor : .secondaryLabelColor
        label.textColor = hovered ? .labelColor : .secondaryLabelColor
        copied.textColor = .controlAccentColor
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        press(true)
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            let now = bounds.contains(convert(next.locationInWindow, from: nil))
            if now != inside { inside = now; press(inside) }
            if next.type == .leftMouseUp { break }
        }
        press(false)
        if inside { performCopy() }
    }

    /// The capsule gives a little under the pointer and springs back.
    private func press(_ down: Bool) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else { return }
        let scale: CGFloat = down ? 0.96 : 1
        let w = bounds.width, h = bounds.height
        // A layer-backed view's layer is anchored at its corner: scale about the middle.
        let to = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(w / 2, h / 2, 0), scale, scale, 1), -w / 2, -h / 2, 0)
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = layer.presentation()?.transform ?? layer.transform
        spring.toValue = to
        spring.mass = 1
        spring.stiffness = 520
        spring.damping = 30
        spring.duration = spring.settlingDuration
        layer.transform = to
        layer.add(spring, forKey: "press")
    }

    // MARK: Copy

    private func performCopy() {
        onCopy?()
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        show(copied: true)
        revert?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.show(copied: false) }
        revert = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// "Copied", held (screenshots).
    func checkShowCopied() { show(copied: true) }

    private func show(copied on: Bool) {
        guard on != showingCopied || on else { return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let again = on && showingCopied
        showingCopied = on
        // The glyph draws into a checkmark and back (the system's symbol transition).
        if let image = on ? Self.checkSymbol : Self.linkSymbol, !again {
            if reduce { glyph.image = image } else { glyph.setSymbolImage(image, contentTransition: .replace.downUp) }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduce || again ? 0 : 0.3
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            context.allowsImplicitAnimation = true
            label.animator().alphaValue = on ? 0 : 1
            copied.animator().alphaValue = on ? 1 : 0
            let h = ceil(label.intrinsicContentSize.height)
            let rest = ((clip.bounds.height - h) / 2).rounded()
            let slide = reduce ? 0 : clip.bounds.height * 0.7
            label.animator().setFrameOrigin(NSPoint(x: 0, y: on ? rest + slide : rest))
            copied.animator().setFrameOrigin(NSPoint(x: 0, y: on ? rest : rest - slide))
            needsDisplay = true
            displayIfNeeded()
        }
        guard on, !reduce else { return }
        // A tint runs across the capsule once, left to right.
        let band = bounds.width * 0.6
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.frame = CGRect(x: 0, y: 0, width: band, height: bounds.height)
        CATransaction.commit()
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = -band / 2
        run.toValue = bounds.width + band / 2
        let shown = CAKeyframeAnimation(keyPath: "opacity")
        shown.values = [0, 1, 1, 0]
        shown.keyTimes = [0, 0.15, 0.8, 1]
        let group = CAAnimationGroup()
        group.animations = [run, shown]
        group.duration = 0.6
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        sweep.add(group, forKey: "sweep")
    }
}

/// "Page Link Copied": a small glass pill over a window, for a copy that has
/// no control of its own to answer with (File ▸ Copy Page Link, a row's
/// menu). It arrives on a spring under the toolbar, its link glyph draws
/// into a checkmark, and it leaves by itself. It never takes a click.
@MainActor
enum CopyToast {
    private static var shown: [ObjectIdentifier: ToastView] = [:]
    /// Screenshots (`-BitShow copylink:toast`): the pill stays.
    static var staysForChecks = false

    static func show(_ text: String, in window: NSWindow?) {
        guard let window, let host = window.contentView else { return }
        let key = ObjectIdentifier(window)
        shown[key]?.dismiss(animated: false)
        let toast = ToastView(text: text)
        toast.onGone = { [weak toast] in if shown[key] === toast { shown[key] = nil } }
        shown[key] = toast
        let size = toast.fittingSize
        // Under the toolbar, in the middle of the content.
        let top = window.contentLayoutRect.maxY - 14
        toast.frame = NSRect(x: ((host.bounds.width - size.width) / 2).rounded(), y: top - size.height, width: size.width, height: size.height)
        toast.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin]
        host.addSubview(toast, positioned: .above, relativeTo: nil)
        toast.present()
    }
}

final class ToastView: NSView {
    var onGone: (() -> Void)?
    private let glass = NSGlassEffectView()
    private let glyph = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var leave: DispatchWorkItem?
    static let height: CGFloat = 32

    init(text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        glyph.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        glyph.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        glyph.contentTintColor = .controlAccentColor
        label.stringValue = text
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let stack = NSStackView(views: [glyph, label])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 14)
        glass.contentView = stack
        glass.cornerRadius = Self.height / 2
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks go to what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func present() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let layer, !reduce {
            let w = bounds.width, h = bounds.height
            // From a little smaller and higher (the layer is anchored at its corner: scale about the middle).
            var from = CATransform3DMakeTranslation(w / 2, h / 2 + 10, 0)
            from = CATransform3DScale(from, 0.88, 0.88, 1)
            from = CATransform3DTranslate(from, -w / 2, -h / 2, 0)
            let spring = CASpringAnimation(keyPath: "transform")
            spring.fromValue = from
            spring.toValue = CATransform3DIdentity
            spring.mass = 1
            spring.stiffness = 380
            spring.damping = 24
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "arrive")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.16
            layer.add(fade, forKey: "fade")
        }
        // The link becomes a checkmark once it has landed.
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduce ? 0 : 0.22)) { [weak self] in
            guard let self, let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil) else { return }
            if reduce { self.glyph.image = check } else { self.glyph.setSymbolImage(check, contentTransition: .replace.downUp) }
        }
        guard !CopyToast.staysForChecks else { return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss(animated: true) }
        leave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7, execute: work)
    }

    func dismiss(animated: Bool) {
        leave?.cancel()
        leave = nil
        guard animated, superview != nil else {
            removeFromSuperview()
            onGone?()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.removeFromSuperview()
                self?.onGone?()
            }
        })
    }
}
