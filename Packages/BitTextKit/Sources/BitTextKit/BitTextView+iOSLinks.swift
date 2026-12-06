#if os(iOS)
import UIKit
import UniformTypeIdentifiers
import BitKit

// The text view's taps (links, dates, checkboxes, attachments) and link previews.
extension BitTextView {
    // MARK: - Attachments

    /// Images (and PDFs) on the pasteboard: stored as blobs, one line each.
    func insertPastedAttachments() -> Bool {
        let pb = UIPasteboard.general
        guard callbacks.storeAttachment != nil, !pb.hasStrings || pb.hasImages else { return false }
        var files: [IncomingFile] = []
        if let pdf = pb.data(forPasteboardType: UTType.pdf.identifier) { files.append(IncomingFile(data: pdf, mime: "application/pdf")) }
        for image in pb.images ?? [] {
            let alpha = image.cgImage.map { [.first, .last, .premultipliedFirst, .premultipliedLast].contains($0.alphaInfo) } ?? false
            if let file = Self.imageFile(hasAlpha: alpha, png: { image.pngData() }, jpeg: { image.jpegData(compressionQuality: $0) }) {
                files.append(file)
            }
        }
        return storeAttachments(files, at: selectedRange.location)
    }

    // MARK: - Taps on links, dates, checkboxes and attachments

    func tapTarget(at point: CGPoint) -> EditorEngine.Target? {
        if let src = attachment(at: point) { return .attachment(src) }
        guard !engine.document.lines.isEmpty, let pos = closestPosition(to: point) else { return nil }
        let offset = self.offset(from: beginningOfDocument, to: pos)
        let doc = engine.document
        let line = doc.lines[doc.lineIndex(containing: offset)]
        // Checkbox: the drawn box sits over the hidden `- [ ] ` slot.
        if case .task = line.style.block,
           let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }),
           let r = textRange((line.start + marker.range.lowerBound)..<(line.start + marker.range.upperBound)) {
            if EditorMetrics.taskTapRect(slot: firstRect(for: r), size: engine.theme.bodySize).contains(point), engine.storage.length > line.start + marker.range.lowerBound,
               engine.storage.attribute(.bitDecoration, at: line.start + marker.range.lowerBound, effectiveRange: nil) != nil {
                return .task(line: doc.lineIndex(containing: offset))
            }
        }
        // A link, a date or a tag: anywhere on its text, the full height of its lines. Not one
        // whose source shows (the caret is on it): a tap in it moves the caret, to edit it.
        // (A checkbox counts where it's drawn, above, not by its characters.)
        guard let hit = linkHit(at: point, insertion: offset), !(isFirstResponder && showsSource(hit)) else { return nil }
        return hit.target
    }

    /// What a tap at `point` would open (checks).
    @_spi(Checks) public func checkTapTarget(at point: CGPoint) -> String? {
        tapTarget(at: point).map { String(describing: $0) }
    }

    /// The first link of the page whose text has `needle`: the rects of its lines, and the end of its text (checks).
    @_spi(Checks) public func checkLinkRects(containing needle: String) -> (rects: [CGRect], end: Int) {
        let string = engine.storage.string as NSString
        let found = string.range(of: needle)
        guard found.location != NSNotFound else { return ([], 0) }
        let paragraph = string.paragraphRange(for: found)
        var range = NSRange()
        for key in [NSAttributedString.Key.bitLink, .bitURL] where engine.storage.attribute(key, at: found.location, longestEffectiveRange: &range, in: paragraph) != nil {
            return (lineRects(for: range), NSMaxRange(found))
        }
        return ([], 0)
    }

    /// The titles of the long-press menu at `point` (checks): nil when no menu would show.
    @_spi(Checks) public func checkLinkMenuTitles(at point: CGPoint) -> [String]? {
        linkMenuHandler.owner = self
        return linkMenuHandler.actions(at: point)?.map(\.title)
    }

    func handleTap(_ target: EditorEngine.Target, at point: CGPoint) {
        // An image: the first tap selects it, a tap on the selected one opens it.
        if case .attachment(let src) = target, let hit = imageHit(at: point), hit.source == src, selectedImage?.line != hit.line {
            return selectImage(hit)
        }
        deselectImage()
        let wasEditing = isFirstResponder
        guard open(target), case .task = target else { return }
        undoManager?.setActionName("Toggle Task")
        if !wasEditing { flushStyles() }
        Self.taskHaptic.impactOccurred()
        Self.taskHaptic.prepare()
    }

    /// One prepared generator for the checkbox tap.
    private static let taskHaptic = UIImpactFeedbackGenerator(style: .light)

    // MARK: - Link previews


    /// The link menu and the image drag, once the view is on
    /// screen and after the first frame: making them isn't part of opening a page.
    func installTouchInteractions() {
        guard !installedTouchInteractions else { return }
        installedTouchInteractions = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            linkMenuHandler.owner = self
            addInteraction(UIContextMenuInteraction(delegate: linkMenuHandler))
            imageDrag.install(on: self)
        }
    }

    /// The lines a link's text covers, for the menu's lifted preview.
    fileprivate func linkPreview(_ range: NSRange) -> UITargetedPreview? {
        guard let r = textRange(range.location..<NSMaxRange(range)) else { return nil }
        let rects = selectionRects(for: r).map(\.rect).filter { $0.width > 1 && !$0.isNull }
        guard !rects.isEmpty else { return nil }
        let params = UIPreviewParameters(textLineRects: rects.map { NSValue(cgRect: $0.insetBy(dx: -3, dy: -1)) })
        params.backgroundColor = backgroundColor
        return UITargetedPreview(view: self, parameters: params)
    }

    /// A web link's preview in its menu: its text, and under it where it goes.
    private final class WebLinkPreview: UIViewController {
        private let text: String, address: String
        init(text: String, address: String) {
            self.text = text
            self.address = address
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func loadView() {
            let title = UILabel()
            title.text = text
            title.font = .preferredFont(forTextStyle: .headline)
            title.numberOfLines = 2
            let where_ = UILabel()
            where_.text = address
            where_.font = .preferredFont(forTextStyle: .subheadline)
            where_.textColor = .secondaryLabel
            where_.numberOfLines = 2
            where_.lineBreakMode = .byTruncatingMiddle
            let stack = UIStackView(arrangedSubviews: [title, where_])
            stack.axis = .vertical
            stack.spacing = 3
            stack.isLayoutMarginsRelativeArrangement = true
            stack.directionalLayoutMargins = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
            let root = UIView()
            root.backgroundColor = .secondarySystemGroupedBackground
            stack.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(stack)
            NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: root.topAnchor), stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                                         stack.leadingAnchor.constraint(equalTo: root.leadingAnchor), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor)])
            view = root
            let width: CGFloat = 300
            let height = stack.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            preferredContentSize = CGSize(width: width, height: ceil(height))
        }
    }

    final class LinkMenuHandler: NSObject, UIContextMenuInteractionDelegate {
        weak var owner: BitTextView?
        private var current: (target: EditorEngine.Target, range: NSRange)?

        /// The link at `location`: a page link or a web link, anywhere on its text.
        private func link(at location: CGPoint) -> LinkHit? {
            guard let owner, owner.markedTextRange == nil, let position = owner.closestPosition(to: location),
                  let hit = owner.linkHit(at: location, insertion: owner.offset(from: owner.beginningOfDocument, to: position)), hit.isLink else { return nil }
            return hit
        }

        /// Edit Link: the caret goes into the link, the keyboard comes up, and its source shows.
        private func editAction(_ hit: LinkHit) -> UIAction {
            UIAction(title: "Edit Link", image: UIImage(systemName: "pencil")) { [weak owner] _ in
                owner?.becomeFirstResponder()
                owner?.editLink(hit)
            }
        }

        /// A web link's menu, as the system's for a link: Open Link, Copy Link, Share…, and Edit Link.
        fileprivate func actions(at location: CGPoint) -> [UIAction]? {
            guard let owner, let hit = link(at: location) else { return nil }
            guard case .web(let link) = hit.target else { return [editAction(hit)] }
            return [
                UIAction(title: "Open Link", image: UIImage(systemName: "safari")) { [weak owner] _ in _ = owner?.open(hit.target) },
                UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = link },
                UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak owner] _ in
                    guard let owner, let url = URL(string: link), var top = owner.window?.rootViewController else { return }
                    while let next = top.presentedViewController { top = next }
                    let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    share.popoverPresentationController?.sourceView = owner
                    share.popoverPresentationController?.sourceRect = owner.lineRects(for: hit.range).first ?? .zero
                    top.present(share, animated: true)
                },
                editAction(hit),
            ]
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let owner, let hit = link(at: location) else { return nil }
            current = (hit.target, hit.range)
            switch hit.target {
            case .page(let id): return owner.linkMenu?(id, nil, editAction(hit))
            case .heading(let id, let heading): return owner.linkMenu?(id, heading, editAction(hit))
            case .web(let link):
                // Its preview is a card with the link's text and its address (no page is loaded: bit has no web views).
                guard let actions = actions(at: location) else { return nil }
                var text = (owner.engine.storage.string as NSString).substring(with: hit.range)
                if text.hasSuffix("]") { text.removeLast() }
                return UIContextMenuConfiguration(identifier: nil, previewProvider: { WebLinkPreview(text: text, address: link) }) { _ in UIMenu(children: actions) }
            default: return nil
            }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            current.flatMap { owner?.linkPreview($0.range) }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                    animator: any UIContextMenuInteractionCommitAnimating) {
            guard let target = current?.target else { return }
            animator.preferredCommitStyle = .pop
            animator.addCompletion { [weak owner] in _ = owner?.open(target) }
        }
    }
}
#endif
