import UIKit
import BitKit
import BitTextKit

/// ⋯ ▸ Print or Export (M3): pick a print template from live previews of
/// this page, then the share sheet (which has Print, Save to Files, AirDrop…).
/// The choice is remembered on the page (synced).
enum PDFExport {
    static func run(pageId: String?, markdown: String, font: PageFont, from controller: UIViewController) {
        let picker = PrintPickerController(pageId: pageId, markdown: markdown, font: font)
        // Large only; opaque too while it's pulled down (`makeSheetOpaque`).
        controller.presentSheet(picker, detents: [.large()])
    }
}

final class PrintPickerController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private let pageId: String?
    private let markdown: String
    private let font: PageFont
    private let templates = PrintTemplate.allCases
    private var selected: PrintTemplate
    private var printFont: PrintFont
    private var pdfs: [String: Data] = [:]
    private var thumbs: [PrintTemplate: UIImage] = [:]
    private let fontControl = UISegmentedControl(items: PrintFont.allCases.map(\.title))

    private func key(_ t: PrintTemplate) -> String { choice(t).stored }
    private func choice(_ t: PrintTemplate) -> PrintChoice { PDFRendering.choice(t, font: printFont) }
    private var collection: UICollectionView!
    private let preview = UIImageView()
    private let detail = UILabel()
    /// Under the font choice: why a template without one has it off.
    private let fontNote = UILabel()

    init(pageId: String?, markdown: String, font: PageFont) {
        self.pageId = pageId
        self.markdown = markdown
        self.font = font
        let c = PrintChoice(stored: pageId.flatMap { App.store.page($0)?.printTemplate })
        selected = c.template
        printFont = PDFRendering.font(c, pageFont: font)
        super.init(nibName: nil, bundle: nil)
        title = "Print or Export"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let share = UIBarButtonItem(title: "Share PDF…", image: UIImage(systemName: "square.and.arrow.up"), primaryAction: UIAction { [weak self] _ in
            self?.share()
        })
        share.style = .prominent
        navigationItem.rightBarButtonItem = share

        // The selected template, big, on paper.
        preview.contentMode = .scaleAspectFit
        preview.backgroundColor = .white
        preview.layer.shadowColor = UIColor.black.cgColor
        preview.layer.shadowOpacity = 0.18
        preview.layer.shadowRadius = 10
        preview.layer.shadowOffset = CGSize(width: 0, height: 3)
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.isAccessibilityElement = true
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.textAlignment = .center
        detail.numberOfLines = 0
        detail.translatesAutoresizingMaskIntoConstraints = false

        // Templates in a row of small pages.
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = CGSize(width: 92, height: 156)
        layout.minimumLineSpacing = 14
        layout.sectionInset = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        collection.register(TemplateCell.self, forCellWithReuseIdentifier: "t")
        collection.dataSource = self
        collection.delegate = self
        collection.translatesAutoresizingMaskIntoConstraints = false

        styleFontNames()
        fontControl.selectedSegmentIndex = PrintFont.allCases.firstIndex(of: printFont) ?? 0
        fontControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            printFont = PrintFont.allCases[fontControl.selectedSegmentIndex]
            renderAll()
        }, for: .valueChanged)
        fontControl.translatesAutoresizingMaskIntoConstraints = false
        fontNote.font = .preferredFont(forTextStyle: .caption1)
        fontNote.textColor = .secondaryLabel
        fontNote.textAlignment = .center
        fontNote.text = " "
        fontNote.translatesAutoresizingMaskIntoConstraints = false
        // The preview is what gives way: the rendered page's image asked for its own
        // height at the same priority as the font choice, which was squeezed to a hairline.
        preview.setContentCompressionResistancePriority(.defaultLow - 1, for: .vertical)
        preview.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        preview.setContentHuggingPriority(.defaultLow - 1, for: .vertical)
        preview.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        for v in [detail, fontControl, fontNote] as [UIView] {
            v.setContentCompressionResistancePriority(.required, for: .vertical)
            v.setContentHuggingPriority(.required, for: .vertical)
        }
        view.addSubview(preview)
        view.addSubview(detail)
        view.addSubview(fontControl)
        view.addSubview(fontNote)
        view.addSubview(collection)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collection.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -12),
            collection.heightAnchor.constraint(equalToConstant: 160),
            detail.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 20),
            detail.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -20),
            detail.bottomAnchor.constraint(equalTo: fontControl.topAnchor, constant: -12),
            fontControl.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            fontControl.widthAnchor.constraint(equalToConstant: 240),
            fontControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            fontNote.topAnchor.constraint(equalTo: fontControl.bottomAnchor, constant: 6),
            fontNote.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 20),
            fontNote.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -20),
            fontNote.bottomAnchor.constraint(equalTo: collection.topAnchor, constant: -10),
            preview.topAnchor.constraint(equalTo: g.topAnchor, constant: 16),
            preview.bottomAnchor.constraint(equalTo: detail.topAnchor, constant: -14),
            preview.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            preview.widthAnchor.constraint(equalTo: preview.heightAnchor, multiplier: 210.0 / 297.0),
            preview.widthAnchor.constraint(lessThanOrEqualTo: g.widthAnchor, constant: -40),
        ])
        renderAll()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let i = templates.firstIndex(of: selected) {
            collection.selectItem(at: IndexPath(item: i, section: 0), animated: false, scrollPosition: .centeredHorizontally)
        }
    }

    /// The selected template first, then the rest, one at a time.
    private func renderAll() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            show(selected)
            for t in [selected] + templates.filter({ $0 != selected }) {
                if pdfs[key(t)] != nil, thumbs[t] != nil, !t.hasFontChoice { continue }
                let o = PDFRendering.options(for: pageId.flatMap { App.store.page($0) }, choice: choice(t), pageFont: font)
                let k = key(t)
                let pdf: Data
                if let cached = pdfs[k] { pdf = cached } else {
                    guard let rendered = try? await PDFRendering.render(markdown: markdown, options: o).pdf else { continue }
                    pdf = rendered
                }
                pdfs[k] = pdf
                thumbs[t] = PDFRendering.thumbnail(pdf, width: 180)
                if let i = templates.firstIndex(of: t) {
                    (collection.cellForItem(at: IndexPath(item: i, section: 0)) as? TemplateCell)?.image = thumbs[t]
                }
                if t == selected { show(t) }
            }
        }
    }

    /// "New York" is set in New York (the system serif), as a font menu shows
    /// each face. A segment can't take its own font, so its title is drawn into
    /// a template image the control tints like its text (the owner's note).
    private func styleFontNames() {
        let size: CGFloat = 15
        let sans = UIFont.systemFont(ofSize: size, weight: .medium)
        fontControl.setTitleTextAttributes([.font: sans], for: .normal)
        guard let i = PrintFont.allCases.firstIndex(of: .serif),
              let serif = sans.fontDescriptor.withDesign(.serif).map({ UIFont(descriptor: $0, size: size) }) else { return }
        let title = NSAttributedString(string: PrintFont.serif.title, attributes: [.font: serif, .foregroundColor: UIColor.black])
        let bounds = title.boundingRect(with: CGSize(width: 400, height: 100), options: [.usesLineFragmentOrigin], context: nil)
        let image = UIGraphicsImageRenderer(size: CGSize(width: ceil(bounds.width), height: ceil(serif.lineHeight))).image { _ in
            title.draw(at: .zero)
        }.withRenderingMode(.alwaysTemplate)
        image.accessibilityLabel = PrintFont.serif.title
        fontControl.setImage(image, forSegmentAt: i)
    }

    private func show(_ t: PrintTemplate) {
        // Off with the stock disabled look (still readable), and the reason under it.
        fontControl.isEnabled = t.hasFontChoice
        fontNote.text = t.hasFontChoice ? " " : "\(t.title) sets its own font."
        guard let pdf = pdfs[key(t)] else { preview.image = nil; return }
        preview.image = PDFRendering.thumbnail(pdf, width: 600)
        detail.text = "\(t.title) — \(t.summary)\n\(PDFRendering.pageCount(pdf))"
        preview.accessibilityLabel = "Preview, \(t.title)"
    }

    private func share() {
        let t = selected
        guard let pdf = pdfs[key(t)] else { return }
        PDFRendering.remember(choice(t), pageId: pageId, pageFont: font)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(PDFRendering.fileName(pageId: pageId))
        try? pdf.write(to: url)
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }

    // MARK: - Collection

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { templates.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "t", for: indexPath) as! TemplateCell
        let t = templates[indexPath.item]
        cell.title = t.title
        cell.image = thumbs[t]
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        selected = templates[indexPath.item]
        UISelectionFeedbackGenerator().selectionChanged()
        show(selected)
    }
}

/// A small page with the template's name under it; the selected one gets an accent ring.
private final class TemplateCell: UICollectionViewCell {
    private let page = UIImageView()
    private let label = UILabel()

    var image: UIImage? { didSet { page.image = image } }
    var title: String = "" { didSet { label.text = title; accessibilityLabel = title } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        page.backgroundColor = .white
        page.contentMode = .scaleAspectFit
        page.layer.cornerRadius = 4
        page.layer.cornerCurve = .continuous
        page.clipsToBounds = true
        applyBorder()
        // A layer's color is fixed: resolve it again when light and dark switch.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: Self, _: UITraitCollection) in cell.applyBorder() }
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        for v in [page, label] { v.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(v) }
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            page.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 3),
            page.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -3),
            page.heightAnchor.constraint(equalTo: page.widthAnchor, multiplier: 297.0 / 210.0),
            label.topAnchor.constraint(equalTo: page.bottomAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func applyBorder() {
        page.layer.borderWidth = isSelected ? 2.5 : 1 / UIScreen.main.scale
        page.layer.borderColor = (isSelected ? UIColor.tintColor : UIColor.separator).resolvedColor(with: traitCollection).cgColor
    }

    override var isSelected: Bool {
        didSet {
            applyBorder()
            label.font = isSelected ? .preferredFont(forTextStyle: .caption1).withTraits(.traitBold) : .preferredFont(forTextStyle: .caption1)
            accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }
}

private extension UIFont {
    func withTraits(_ t: UIFontDescriptor.SymbolicTraits) -> UIFont {
        fontDescriptor.withSymbolicTraits(t).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}
