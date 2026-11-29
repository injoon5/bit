import AppKit
import BitKit
import BitTextKit

/// The page's "Aa" popover (PLAN §1): font, width, focus mode, counts.
/// Share link joins in M4, when there is a server to share from (M1-6).
final class PageSettingsViewController: NSViewController {
    private let pageId: String
    private let text: String
    private weak var window: MainWindowController?
    private var page: Page? { App.store.page(pageId) }

    init(pageId: String, text: String, window: MainWindowController) {
        self.pageId = pageId
        self.text = text
        self.window = window
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let page = self.page
        let font = NSSegmentedControl(labels: ["SF Pro", "New York"], trackingMode: .selectOne,
                                      target: self, action: #selector(fontChanged(_:)))
        font.selectedSegment = page?.font == PageFont.newYork.rawValue ? 1 : 0
        font.segmentDistribution = .fillEqually
        let width = NSSegmentedControl(labels: ["Narrow", "Standard", "Wide"], trackingMode: .selectOne,
                                       target: self, action: #selector(widthChanged(_:)))
        width.selectedSegment = PageWidth.allCases.firstIndex { $0.rawValue == (page?.width ?? PageWidth.standard.rawValue) } ?? 1
        width.segmentDistribution = .fillEqually
        let focus = NSSwitch()
        focus.state = window?.isFocusMode == true ? .on : .off
        focus.target = self
        focus.action = #selector(focusChanged(_:))

        let words = PageText.wordCount(text)
        let chars = text.count
        let minutes = max(1, Int((Double(words) / 230).rounded()))
        let stats = NSTextField(labelWithString: "\(words.formatted()) words · \(chars.formatted()) characters · \(minutes) min read")
        stats.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        stats.textColor = .secondaryLabelColor

        let grid = NSGridView(views: [
            [label("Font"), font],
            [label("Width"), width],
            [label("Focus Mode"), focus],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        font.widthAnchor.constraint(equalToConstant: 220).isActive = true
        width.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let stack = NSStackView(views: [grid, stats])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        view = stack
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.textColor = .secondaryLabelColor
        return l
    }

    @objc private func fontChanged(_ sender: NSSegmentedControl) {
        let font = sender.selectedSegment == 1 ? PageFont.newYork : .sfPro
        let w = page?.width
        Task { try? await App.store.setSettings(pageId, font: font.rawValue, width: w) }
    }

    @objc private func widthChanged(_ sender: NSSegmentedControl) {
        let width = PageWidth.allCases[sender.selectedSegment]
        let f = page?.font
        Task { try? await App.store.setSettings(pageId, font: f, width: width.rawValue) }
    }

    @objc private func focusChanged(_ sender: NSSwitch) {
        window?.toggleFocusMode(sender)
    }
}

/// Page icon: a system color and, optionally, a symbol from a curated list (Q-P).
/// Neither SDK has a symbol picker, so this is a stock color row and a stock
/// `NSCollectionView` grid.
final class IconPickerViewController: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let pageId: String
    private var colorButtons: [NSButton] = []
    private let collection = NSCollectionView()
    private var symbol: String?
    private var color: String?

    init(pageId: String) {
        self.pageId = pageId
        let page = App.store.page(pageId)
        symbol = page?.icon
        color = page?.iconColor
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var defaultSymbol: String { App.store.page(pageId)?.kind.defaultSymbol ?? "doc.text" }

    override func loadView() {
        // Color row: default tint first, then the system colors.
        let colors: [IconColor?] = [nil] + IconColor.allCases
        let row = NSStackView()
        row.spacing = 6
        for c in colors {
            let b = NSButton(image: swatch(c, selected: c?.rawValue == color), target: self, action: #selector(pickColor(_:)))
            b.isBordered = false
            b.tag = c.map { IconColor.allCases.firstIndex(of: $0)! + 1 } ?? 0
            b.toolTip = c?.name ?? "Default"
            b.setAccessibilityLabel(c?.name ?? "Default color")
            row.addArrangedSubview(b)
            colorButtons.append(b)
        }

        let layout = NSCollectionViewGridLayout()
        layout.minimumItemSize = NSSize(width: 34, height: 34)
        layout.maximumItemSize = NSSize(width: 34, height: 34)
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.maximumNumberOfColumns = 8
        collection.collectionViewLayout = layout
        collection.register(SymbolItem.self, forItemWithIdentifier: SymbolItem.id)
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.backgroundColors = [.clear]
        let scroll = NSScrollView()
        scroll.documentView = collection
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: 8 * 38),
            scroll.heightAnchor.constraint(equalToConstant: 7 * 38),
        ])
        let reset = NSButton(title: "Reset", target: self, action: #selector(resetIcon(_:)))
        reset.controlSize = .small

        let stack = NSStackView(views: [row, scroll, reset])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        view = stack
        DispatchQueue.main.async { [weak self] in self?.selectCurrentSymbol() }
    }

    private func swatch(_ c: IconColor?, selected: Bool) -> NSImage {
        let name = selected ? "checkmark.circle.fill" : "circle.fill"
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
            .applying(.init(paletteColors: selected ? [.white, c?.platformColor ?? .controlAccentColor] : [c?.platformColor ?? .controlAccentColor]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
    }

    private func selectCurrentSymbol() {
        let current = symbol ?? defaultSymbol
        if let i = PageSymbols.curated.firstIndex(of: current) {
            collection.selectionIndexPaths = [IndexPath(item: i, section: 0)]
        }
    }

    private func save() {
        let s = symbol == defaultSymbol ? nil : symbol
        let c = color
        let id = pageId
        Task { try? await App.store.setIcon(id, symbol: s, color: c) }
        collection.reloadData()
        selectCurrentSymbol()
    }

    @objc private func pickColor(_ sender: NSButton) {
        color = sender.tag == 0 ? nil : IconColor.allCases[sender.tag - 1].rawValue
        for b in colorButtons {
            let c = b.tag == 0 ? nil : IconColor.allCases[b.tag - 1]
            b.image = swatch(c, selected: c?.rawValue == color)
        }
        save()
    }

    @objc private func resetIcon(_ sender: Any?) {
        symbol = nil
        color = nil
        pickColor(colorButtons[0])
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        PageSymbols.curated.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: SymbolItem.id, for: indexPath) as! SymbolItem
        let name = PageSymbols.curated[indexPath.item]
        item.configure(symbol: name, tint: color.flatMap(IconColor.init(rawValue:))?.platformColor)
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let i = indexPaths.first?.item else { return }
        symbol = PageSymbols.curated[i]
        save()
    }
}

/// One symbol cell: the stock selection look of a collection view item.
final class SymbolItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("symbol")
    private let image = NSImageView()

    override func loadView() {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.cornerRadius = 7
        image.translatesAutoresizingMaskIntoConstraints = false
        image.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        box.addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        view = box
        imageView = image
    }

    func configure(symbol: String, tint: NSColor?) {
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)
        image.contentTintColor = tint ?? .secondaryLabelColor
    }

    override var isSelected: Bool {
        didSet {
            view.layer?.backgroundColor = isSelected ? NSColor.quaternarySystemFill.cgColor : nil
        }
    }
}
