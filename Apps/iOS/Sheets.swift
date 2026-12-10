import UIKit
import BitKit
import BitTextKit

// MARK: - Page actions (context menu, editor ⋯ menu)

/// One page menu everywhere a page shows (B4, B6): the Library rows and
/// cards, the editor's ⋯, collection rows, Tasks and search results. Up to
/// four inline sections, destructive last: the page (Open, Pin, New Subpage,
/// Move, Duplicate, Icon), what the screen adds (`content`), sharing (Open on <Device>
/// while one is near, Share, Export (a submenu with the screen's `exports`), and
/// the screen's `output`), then Move to Trash, which Undo takes back.
enum PageActions {
    static func menu(for s: PageSummary, from vc: UIViewController, sourceView: UIView?,
                     open: (() -> Void)? = nil, onDeleted: @escaping () -> Void,
                     content: [UIMenuElement] = [], exports: [UIMenuElement] = [], output: [UIMenuElement] = [],
                     screenMenu: Bool = false) -> UIMenu {
        var top: [UIMenuElement] = []
        /// Pin, Move and Duplicate: a screen's ⋯ shows them as one row of three (`screenMenu`).
        var quick: [UIMenuElement] = []
        if let open {
            top.append(UIAction(title: "Open", image: UIImage(systemName: "doc.text")) { _ in open() })
        }
        // A saved search: what fits it of the page menu, plus its name and query.
        if s.kind == .search {
            top += [
                UIAction(title: "Rename…", image: UIImage(systemName: "pencil")) { [weak vc] _ in SavedSearches.rename(s.id, from: vc) },
                UIAction(title: "Edit Query…", image: UIImage(systemName: "magnifyingglass")) { [weak vc] _ in SavedSearches.editQuery(s.id, from: vc) },
                UIAction(title: s.pinned ? "Unpin" : "Pin", image: UIImage(systemName: s.pinned ? "pin.slash" : "pin")) { _ in
                    Task { try? await App.store.setPinned(s.id, !s.pinned) }
                },
                UIAction(title: "Icon & Color…", image: UIImage(systemName: "paintpalette")) { _ in
                    IconPickerSheet.present(pageId: s.id, from: vc)
                },
            ]
            let trash = UIAction(title: "Move to Trash", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak vc] _ in
                PageUndo.trash(s.id)
                if vc?.canBecomeFirstResponder == true { vc?.becomeFirstResponder() }
                onDeleted()
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: top), UIMenu(options: .displayInline, children: [trash])])
        }
        let pin = UIAction(title: s.pinned ? "Unpin" : "Pin", image: UIImage(systemName: s.pinned ? "pin.slash" : "pin")) { _ in
            Task { try? await App.store.setPinned(s.id, !s.pinned) }
        }
        top.append(pin)
        quick.append(pin)
        if s.kind != .daily && s.kind != .template {
            top.append(UIAction(title: "New Subpage", image: UIImage(systemName: "plus")) { [weak vc] _ in
                if let vc { PageHost.newPage(parent: s.id, from: vc) }
            })
            let move = UIAction(title: "Move…", image: UIImage(systemName: "folder")) { _ in
                vc.present(UINavigationController(rootViewController: MovePageSheet(pageId: s.id)), animated: true)
            }
            top.append(move)
            quick.append(move)
        }
        // As File ▸ Duplicate on the Mac: the copy sits after the page and opens.
        if s.kind == .note || s.kind == .collection {
            let duplicate = UIAction(title: "Duplicate", image: UIImage(systemName: "plus.square.on.square")) { [weak vc] _ in
                Task { @MainActor in
                    guard let copy = try? await App.store.duplicate(s.id) else { return }
                    vc?.navigationController?.pushViewController(PageRouter.controller(for: copy.id), animated: true)
                }
            }
            top.append(duplicate)
            quick.append(duplicate)
        }
        top.append(UIAction(title: "Icon & Color…", image: UIImage(systemName: "paintpalette")) { _ in
            IconPickerSheet.present(pageId: s.id, from: vc)
        })
        let markdown = UIAction(title: "Export as Markdown", image: UIImage(systemName: "arrow.down.doc")) { _ in
            ShareExport.markdown(rootId: s.id, name: s.displayTitle, from: vc, sourceView: sourceView)
        }
        // A screen with more ways out (a collection: CSV, Print) folds them into one Export submenu.
        let export: UIMenuElement = exports.isEmpty ? markdown
            : UIMenu(title: "Export", image: UIImage(systemName: "arrow.down.doc"), children: [markdown] + exports)
        let share = UIMenu(options: .displayInline, children: NearbyPresence.menuItems(pageId: s.id, from: vc) + [
            UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                ShareExport.share(s, from: vc, sourceView: sourceView)
            },
            export,
        ] + copyLink(s) + output)
        // Undo (shake, three fingers, ⌘Z) brings it back; no confirmation.
        let trash = UIAction(title: "Move to Trash", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak vc] _ in
            PageUndo.trash(s.id)
            // The screen takes first responder (if it can), so shake reaches the step.
            if vc?.canBecomeFirstResponder == true { vc?.becomeFirstResponder() }
            onDeleted()
        }
        var sections: [UIMenu]
        var content = content
        if screenMenu, quick.count == 3 {
            // A screen's ⋯ is capped at about eleven rows (UIKit scrolls the rest out of
            // sight): Pin, Move and Duplicate share one row, as Notes' ⋯ has its quick
            // actions; the page's other items lead the content section.
            sections = [UIMenu(options: .displayInline, preferredElementSize: .medium, children: quick)]
            content = top.filter { e in !quick.contains { $0 === e } } + content
        } else {
            sections = [UIMenu(options: .displayInline, children: top)]
        }
        if !content.isEmpty { sections.append(UIMenu(options: .displayInline, children: content)) }
        sections.append(share)
        // An unsaved day (`Store.dailyDraft`) has nothing to trash yet.
        if s.kind != .template, App.store.unsavedDay(s.id) == nil { sections.append(UIMenu(options: .displayInline, children: [trash])) }
        return UIMenu(children: sections)
    }

    /// ⋯ ▸ Revert To on a screen with the page's text (the editor, a
    /// collection page): its kept versions, newest first. Picking one
    /// shows what restoring it changes, with Cancel and Restore.
    static func revertMenu(_ pageId: String, from vc: UIViewController, session: @escaping () -> PageSession?,
                           text: @escaping () -> String) -> UIMenu {
        let revisions = App.store.revisions(pageId).prefix(RevisionLabels.menuLimit)
        let children: [UIMenuElement] = revisions.isEmpty
            ? [UIAction(title: RevisionLabels.noneTitle, attributes: .disabled) { _ in }]
            : revisions.map { r in
                UIAction(title: RevisionLabels.title(r), subtitle: RevisionLabels.detail(r)) { [weak vc] _ in
                    if let vc { showRevision(r, from: vc, session: session(), text: text) }
                }
            }
        return UIMenu(title: "Revert To", image: UIImage(systemName: "clock.arrow.circlepath"), children: children)
    }

    /// The open text is saved first (so it is kept as a version too); Restore
    /// brings the old text back through the normal merge path, undoable.
    static func showRevision(_ r: Revision, from vc: UIViewController, session: PageSession?, text: () -> String) {
        session?.save()
        RevisionSheet.present(r, current: text(), from: vc) { [weak session] in
            Task { await session?.revert(to: r.id) }
        }
    }

    /// Copy Share Link, for a page that has a share link (a success tap confirms it).
    private static func copyLink(_ s: PageSummary) -> [UIMenuElement] {
        guard let slug = ShareSetting(App.store.page(s.id)?.share)?.slug, let url = ShareService.url(slug) else { return [] }
        return [UIAction(title: "Copy Share Link", image: UIImage(systemName: "link")) { _ in
            UIPasteboard.general.url = url
            Haptics.success()
            CopyToast.show("Share Link Copied", in: nil)
        }]
    }
}

/// The context menu preview: the real page, small and read-only (design 05).
final class PagePreviewController: UIViewController {
    private let pageId: String
    /// A link's preview: the page's start (`PageStart`), from the heading for a heading link.
    private let start: Bool
    private let heading: String?
    init(pageId: String, start: Bool = false, heading: String? = nil) {
        self.pageId = pageId
        self.start = start || heading != nil
        self.heading = heading
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 360, height: 420)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let tv = BitTextView(theme: .iPhone)
        tv.automaticFullLayout = false
        tv.isEditable = false
        tv.isSelectable = false
        let body = App.store.page(pageId)?.body ?? ""
        tv.load(start ? PageStart(body: body, heading: heading, maxLines: 16).markdown : body)
        if let font = App.store.page(pageId)?.font.flatMap(PageFont.init(rawValue:)) { tv.setPage(font: font) }
        tv.textContainerInset.bottom = 16
        // A short page gets a short preview (up to the usual 420 pt), not a card of blank space.
        let fit = tv.sizeThatFits(CGSize(width: preferredContentSize.width, height: .greatestFiniteMagnitude)).height
        preferredContentSize.height = min(420, max(120, ceil(fit)))
        guard fit > 421 else { view = tv; return }
        // More page than the preview holds: its last lines blur and fade out, not a hard cut.
        let root = SoftBottomView(text: tv)
        view = root
    }
}

/// Holds a preview's text where it is cut off: a progressive blur over its bottom
/// (`BottomBlur`), fading into the page's background.
private final class SoftBottomView: UIView {
    private let text: UIView
    private let fade = CAGradientLayer()
    private var laidOut = CGSize.zero

    init(text: UIView) {
        self.text = text
        super.init(frame: .zero)
        backgroundColor = text.backgroundColor ?? .systemBackground
        text.frame = bounds
        text.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(text)
        layer.addSublayer(fade)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SoftBottomView, _) in view.laidOut = .zero; view.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOut, bounds.height > 1 else { return }
        laidOut = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        text.layer.filters = BottomBlur.filter(height: bounds.height, scale: traitCollection.displayScale, opaque: true).map { [$0] }
        // The text is on its own background, so it fades into that color, not into nothing.
        let color = (backgroundColor ?? .systemBackground).resolvedColor(with: traitCollection)
        let part = min(0.9, BottomBlur.reach * 0.7 / bounds.height)
        fade.frame = bounds
        fade.colors = [color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0.45).cgColor, color.cgColor]
        fade.locations = [0, NSNumber(value: Double(1 - part)), NSNumber(value: Double(1 - part * 0.4)), 1]
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        CATransaction.commit()
    }
}

// MARK: - Sheets that fit their content

/// A sheet whose medium-ish detent is exactly its content's height.
protocol FittingSheet: UIViewController {
    var fittingHeight: CGFloat { get }
}

extension FittingSheet {
    /// Re-reads `fittingHeight` (the detent resolver asks the sheet for it).
    func refit() {
        guard let sheet = navigationController?.sheetPresentationController ?? sheetPresentationController else { return }
        sheet.animateChanges { sheet.invalidateDetents() }
    }
}

extension UIViewController {
    /// Presents `root` in a sheet that fits its content (and can grow to large).
    /// `keepsPageLive`: at its fitting height the page behind isn't dimmed
    /// and takes touches, so a change (the Aa sheet's font and width) shows
    /// on the page as you make it (B3). Opaque at its fitting height (`makeSheetOpaque`).
    func presentFitting(_ root: some FittingSheet, keepsPageLive: Bool = false) {
        // An undimmed sheet leaves the page's keyboard up, over the sheet: put it away first.
        if keepsPageLive { view.endEditing(true) }
        let nav = UINavigationController(rootViewController: root)
        nav.makeSheetOpaque()
        if let sheet = nav.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.Identifier("fit")
            sheet.detents = [.custom(identifier: fit) { [weak root] ctx in
                min(ctx.maximumDetentValue, root?.fittingHeight ?? 400)
            }, .large()]
            sheet.prefersGrabberVisible = true
            if keepsPageLive {
                sheet.largestUndimmedDetentIdentifier = fit
                sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            }
        }
        present(nav, animated: true)
    }

    /// Presents `root` in a navigation controller as a sheet at half height
    /// first (`detents`), which the grabber pulls up to large; opaque at its
    /// partial height (`makeSheetOpaque`).
    func presentSheet(_ root: UIViewController, detents: [UISheetPresentationController.Detent] = [.medium(), .large()],
                      grabber: Bool = true) {
        let nav = UINavigationController(rootViewController: root)
        nav.makeSheetOpaque()
        nav.sheetPresentationController?.detents = detents
        nav.sheetPresentationController?.prefersGrabberVisible = grabber
        present(nav, animated: true)
    }

    /// Keeps a sheet opaque at a partial height (rend-a). iOS 27 draws
    /// a sheet there as glass and draws a system background color on its views
    /// as part of that glass, so the page shows through, washed out; a fixed
    /// color is drawn as it is. So the sheet's view and its first screen's view
    /// get `color`, else that screen's own background (a list's grouped gray, a
    /// page's white; white when it has none), resolved for their traits (the
    /// sheet's elevated level), again whenever light and dark switch. Call it
    /// before presenting, on the presented controller.
    func makeSheetOpaque(_ color: UIColor? = nil) {
        func root(_ vc: UIViewController) -> UIViewController { (vc as? UINavigationController)?.viewControllers.first ?? vc }
        root(self).loadViewIfNeeded()
        let color = color ?? root(self).view.backgroundColor.flatMap { $0.cgColor.alpha > 0 ? $0 : nil } ?? .systemBackground
        let apply = { (vc: UIViewController) in
            let fixed = color.resolvedColor(with: vc.traitCollection)
            vc.view.backgroundColor = fixed
            root(vc).view.backgroundColor = fixed
        }
        apply(self)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitUserInterfaceLevel.self]) { (vc: UIViewController, _: UITraitCollection) in
            apply(vc)
        }
    }
}
