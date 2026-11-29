import UIKit
import BitKit
import BitTextKit

// MARK: - Page actions (context menu, editor ⋯ menu)

enum PageActions {
    static func menu(for s: PageSummary, from vc: UIViewController, sourceView: UIView?,
                     onDeleted: @escaping () -> Void, extra: [UIMenuElement] = []) -> UIMenu {
        var top: [UIMenuElement] = [
            UIAction(title: s.pinned ? "Unpin" : "Pin", image: UIImage(systemName: s.pinned ? "pin.slash" : "pin")) { _ in
                Task { try? await App.store.setPinned(s.id, !s.pinned) }
            },
        ]
        if s.kind != .daily && s.kind != .template {
            top.append(UIAction(title: "New Subpage", image: UIImage(systemName: "plus")) { [weak vc] _ in
                if let vc { PageHost.newPage(parent: s.id, from: vc) }
            })
            top.append(UIAction(title: "Move…", image: UIImage(systemName: "folder")) { _ in
                vc.present(UINavigationController(rootViewController: MovePageSheet(pageId: s.id)), animated: true)
            })
        }
        top.append(UIAction(title: "Icon & Color…", image: UIImage(systemName: "paintpalette")) { _ in
            let nav = UINavigationController(rootViewController: IconPickerSheet(pageId: s.id))
            nav.sheetPresentationController?.detents = [.medium(), .large()]
            vc.present(nav, animated: true)
        })
        let share = UIMenu(options: .displayInline, children: extra + [
            UIAction(title: "Export as Markdown", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                ShareExport.markdown(rootId: s.id, name: s.displayTitle, from: vc, sourceView: sourceView)
            },
        ])
        let trash = UIAction(title: "Move to Trash", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            Task { @MainActor in
                try? await App.store.trash(s.id)
                onDeleted()
            }
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: top), share,
                                 UIMenu(options: .displayInline, children: s.kind == .template ? [] : [trash])])
    }
}

/// The context menu preview: the real page, small and read-only (design 05).
final class PagePreviewController: UIViewController {
    private let pageId: String
    init(pageId: String) {
        self.pageId = pageId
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
        tv.load(App.store.page(pageId)?.body ?? "")
        if let font = App.store.page(pageId)?.font.flatMap(PageFont.init(rawValue:)) { tv.setPage(font: font) }
        view = tv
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
    func presentFitting(_ root: some FittingSheet) {
        let nav = UINavigationController(rootViewController: root)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.custom(identifier: .init("fit")) { [weak root] ctx in
                min(ctx.maximumDetentValue, root?.fittingHeight ?? 400)
            }, .large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }
}
