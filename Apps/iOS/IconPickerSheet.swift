import UIKit
import BitKit
import BitTextKit

/// Icon & Color on iPhone, in the manner of the Mac's picker: the colors and
/// the symbols on one grid of seven columns inside the system margins, each
/// mark centered in its column (the owner's note: "placed weird": a color row
/// that ran off the edge mid-swatch, two grids with their own columns, glyphs
/// sitting to the left of their selection square). The chosen color is ringed;
/// the chosen symbol sits white on a disc of the page's color. The sheet opens
/// as tall as the grid (no scrolling at a half height), up to large.
final class IconPickerSheet: UICollectionViewController, FittingSheet {
    nonisolated private enum Item: Hashable, Sendable { case color(String?), symbol(String) }
    private let pageId: String
    private var symbol: String?
    private var color: String?
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    static let columns = 7
    static let swatchRow: CGFloat = 44
    static let symbolRow: CGFloat = 48
    static let sectionGap: CGFloat = 16
    static let edge: CGFloat = 20
    private static var colors: [String?] { [nil] + IconColor.allCases.map(\.rawValue) }

    /// Presents the sheet over `host`: a detent as tall as the grid, then large.
    static func present(pageId: String, from host: UIViewController) {
        let picker = IconPickerSheet(pageId: pageId)
        let nav = UINavigationController(rootViewController: picker)
        nav.makeSheetOpaque()
        if let sheet = nav.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.Identifier("fit")
            sheet.detents = [.custom(identifier: fit) { [weak picker] ctx in min(picker?.fittingHeight ?? 400, ctx.maximumDetentValue) }, .large()]
            sheet.selectedDetentIdentifier = fit
            sheet.prefersGrabberVisible = false
        }
        host.present(nav, animated: true)
    }

    /// The grid's height: both sections and their insets.
    static func gridHeight() -> CGFloat {
        let swatchRows = (colors.count + columns - 1) / columns
        let symbolRows = (PageSymbols.curated.count + columns - 1) / columns
        return 8 + CGFloat(swatchRows) * swatchRow + sectionGap + CGFloat(symbolRows) * symbolRow + 12
    }

    /// The sheet's height: its navigation bar as laid out (the safe area's top), then the grid.
    /// Before the first layout, the bar's own fitting height stands in.
    private(set) var fittingHeight: CGFloat = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.safeAreaInsets.top > 0 else { return }
        let h = view.safeAreaInsets.top + Self.gridHeight()
        if abs(h - fittingHeight) > 0.5 { fittingHeight = h; refit() }
    }

    init(pageId: String) {
        self.pageId = pageId
        let page = App.store.page(pageId)
        symbol = page?.icon
        color = page?.iconColor
        let layout = UICollectionViewCompositionalLayout { section, _ in
            let height = section == 0 ? Self.swatchRow : Self.symbolRow
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(Self.columns)), heightDimension: .absolute(height)))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                                                           repeatingSubitem: item, count: Self.columns)
            let s = NSCollectionLayoutSection(group: group)
            s.contentInsets = .init(top: section == 0 ? 8 : Self.sectionGap, leading: Self.edge, bottom: section == 0 ? 0 : 12, trailing: Self.edge)
            return s
        }
        super.init(collectionViewLayout: layout)
        title = "Icon & Color"
        fittingHeight = UINavigationBar().sizeThatFits(CGSize(width: 390, height: 0)).height + Self.gridHeight()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var defaultSymbol: String { PageIcon.defaultSymbol(pageId) }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = false
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem?.style = .prominent
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Reset", primaryAction: UIAction { [weak self] _ in
            self?.symbol = nil
            self?.color = nil
            self?.save()
        })
        let colorCell = UICollectionView.CellRegistration<SwatchCell, Item> { [weak self] cell, _, item in
            guard let self, case .color(let c) = item else { return }
            cell.configure(color: IconColor.platformColor(c) ?? .tintColor, isDefault: c == nil, selected: c == color)
            cell.accessibilityLabel = c.flatMap(IconColor.init(rawValue:))?.name ?? "Default color"
        }
        let symbolCell = UICollectionView.CellRegistration<SymbolCell, Item> { [weak self] cell, _, item in
            guard let self, case .symbol(let name) = item else { return }
            cell.configure(symbol: name, color: IconColor.platformColor(color), selected: (symbol ?? defaultSymbol) == name)
            cell.accessibilityLabel = name
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, item in
            switch item {
            case .color: cv.dequeueConfiguredReusableCell(using: colorCell, for: ip, item: item)
            case .symbol: cv.dequeueConfiguredReusableCell(using: symbolCell, for: ip, item: item)
            }
        }
        var snap = NSDiffableDataSourceSnapshot<Int, Item>()
        snap.appendSections([0, 1])
        snap.appendItems(Self.colors.map(Item.color), toSection: 0)
        snap.appendItems(PageSymbols.curated.map(Item.symbol), toSection: 1)
        dataSource.apply(snap, animatingDifferences: false)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .color(let c): color = c
        case .symbol(let s): symbol = s
        default: return
        }
        UISelectionFeedbackGenerator().selectionChanged()
        save()
    }

    private func save() {
        PageIcon.save(pageId: pageId, symbol: symbol, color: color)
        var snap = dataSource.snapshot()
        snap.reconfigureItems(snap.itemIdentifiers)
        dataSource.apply(snap, animatingDifferences: false)
    }
}

/// A color: a 28 pt disc centered in its column; the chosen one ringed
/// (2 pt, 3 pt clear of the disc). The default color is the accent with an "A".
private final class SwatchCell: UICollectionViewCell {
    private let disc = UIView()
    private let ring = UIView()
    private let letter = UILabel()
    static let disc: CGFloat = 28

    override init(frame: CGRect) {
        super.init(frame: frame)
        ring.layer.borderWidth = 2
        ring.layer.cornerCurve = .circular
        disc.layer.cornerCurve = .circular
        letter.text = "A"
        letter.font = .systemFont(ofSize: 13, weight: .bold)
        letter.textAlignment = .center
        letter.textColor = .white
        for v in [ring, disc, letter] { v.isUserInteractionEnabled = false; contentView.addSubview(v) }
        isAccessibilityElement = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: SwatchCell, _: UITraitCollection) in cell.resolveRing() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(color: UIColor, isDefault: Bool, selected: Bool) {
        disc.backgroundColor = color
        letter.isHidden = !isDefault
        ring.isHidden = !selected
        resolveRing()
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private func resolveRing() { ring.layer.borderColor = UIColor.secondaryLabel.resolvedColor(with: traitCollection).cgColor }

    override func layoutSubviews() {
        super.layoutSubviews()
        let c = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        let d = Self.disc
        disc.frame = CGRect(x: (c.x - d / 2).rounded(), y: (c.y - d / 2).rounded(), width: d, height: d)
        disc.layer.cornerRadius = d / 2
        ring.frame = disc.frame.insetBy(dx: -5, dy: -5)
        ring.layer.cornerRadius = ring.frame.width / 2
        letter.frame = disc.frame
    }
}

/// A symbol: the glyph centered in its column on a 40 pt disc; the chosen one
/// white on the page's color (the accent by default), the others in that color
/// (secondary by default).
private final class SymbolCell: UICollectionViewCell {
    private let disc = UIView()
    private let glyph = UIImageView()
    static let disc: CGFloat = 40

    override init(frame: CGRect) {
        super.init(frame: frame)
        glyph.contentMode = .center
        glyph.preferredSymbolConfiguration = .init(textStyle: .title3)
        disc.isUserInteractionEnabled = false
        glyph.isUserInteractionEnabled = false
        contentView.addSubview(disc)
        contentView.addSubview(glyph)
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(symbol: String, color: UIColor?, selected: Bool) {
        glyph.image = UIImage(systemName: symbol)
        chosen = selected
        disc.backgroundColor = selected ? (color ?? .tintColor) : .clear
        glyph.tintColor = selected ? .white : (color ?? .secondaryLabel)
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private var chosen = false

    /// A press shows a quiet disc under an unchosen symbol.
    override var isHighlighted: Bool {
        didSet { if !chosen { disc.backgroundColor = isHighlighted ? .tertiarySystemFill : .clear } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d = Self.disc
        disc.frame = CGRect(x: ((contentView.bounds.width - d) / 2).rounded(), y: ((contentView.bounds.height - d) / 2).rounded(), width: d, height: d)
        disc.layer.cornerRadius = d / 2
        // Centered on the disc (the symbol's own alignment rect, so optically centered).
        glyph.frame = disc.frame
    }
}
