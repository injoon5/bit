import AppKit
import BitKit
import BitTextKit

/// Popover content sized by Auto Layout: the view is a plain container with
/// its content pinned at the standard 20 pt popover margins, and the popover
/// takes the fitting size. (Earlier popovers set `view` to a stack view whose
/// fitting size the popover never asked for, so their content was clipped.)
class FittingPopoverViewController: NSViewController {
    static let margin: CGFloat = 20

    func install(_ content: NSView, insets: NSEdgeInsets = NSEdgeInsets(top: margin, left: margin, bottom: margin, right: margin)) {
        let container = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
        view = container
        preferredContentSize = container.fittingSize
    }

    /// A trailing-aligned form label, like System Settings and Pages' inspectors.
    func formLabel(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .right
        return l
    }
}

/// The page's "Aa" popover: font, width, share link, focus mode,
/// counts. Laid out like a macOS form: trailing labels, controls on one
/// leading edge, a separator before the window-level setting, and the counts
/// as a footnote.
final class PageSettingsViewController: FittingPopoverViewController {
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
        // Each font's segment is set in that font, so the choice previews itself.
        let font = NSSegmentedControl(labels: [PageFont.sfPro.title, PageFont.newYork.title], trackingMode: .selectOne,
                                      target: self, action: #selector(fontChanged(_:)))
        font.segmentDistribution = .fillEqually
        font.selectedSegment = page?.font == PageFont.newYork.rawValue ? 1 : 0
        if let ny = NSFont.systemFont(ofSize: NSFont.systemFontSize).fontDescriptor.withDesign(.serif).flatMap({ NSFont(descriptor: $0, size: NSFont.systemFontSize) }) {
            let cell = font.cell as? NSSegmentedCell
            cell?.setToolTip(PageFont.newYork.title, forSegment: 1)
            font.setImage(Self.textImage(PageFont.newYork.title, font: ny), forSegment: 1)
            font.setLabel("", forSegment: 1)
            font.setImage(Self.textImage(PageFont.sfPro.title, font: .systemFont(ofSize: NSFont.systemFontSize)), forSegment: 0)
            font.setLabel("", forSegment: 0)
            font.setAccessibilityLabel("Font")
        }

        let width = NSSegmentedControl(labels: PageWidth.allCases.map(\.title), trackingMode: .selectOne,
                                       target: self, action: #selector(widthChanged(_:)))
        width.segmentDistribution = .fillEqually
        width.selectedSegment = PageWidth.allCases.firstIndex { $0.rawValue == (page?.width ?? PageWidth.standard.rawValue) } ?? 1

        let focus = NSSwitch()
        focus.controlSize = .small
        focus.state = window?.isFocusMode == true ? .on : .off
        focus.target = self
        focus.action = #selector(focusChanged(_:))
        focus.setAccessibilityLabel("Focus Mode")

        let separator = Self.separator()

        // Counts: characters, words and reading time (the iPhone's Aa has the same), no separators.
        func figure(_ f: PageText.Stats.Figure) -> NSView {
            let number = NSTextField(labelWithString: f.value)
            number.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
            let label = NSTextField(labelWithString: f.label)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            let v = NSStackView(views: [number, label])
            v.orientation = .vertical
            v.spacing = 1
            return v
        }
        let stats = NSStackView(views: PageText.stats(text).figures.map(figure))
        stats.spacing = 36

        let focusLabel = NSTextField(labelWithString: "Focus Mode")
        let focusHint = NSTextField(labelWithString: "Dims everything but the text in this window.")
        focusHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        focusHint.textColor = .secondaryLabelColor
        let focusText = NSStackView(views: [focusLabel, focusHint])
        focusText.orientation = .vertical
        focusText.alignment = .leading
        focusText.spacing = 2
        let focusRow = NSStackView(views: [focusText, NSView(), focus])
        focusRow.alignment = .centerY

        // Share: Off / Snapshot / Live, the link, Copy, Edit Link…
        // A stock pop-up button (the up/down chevron control; your note).
        let share = NSPopUpButton(frame: .zero, pullsDown: false)
        share.addItems(withTitles: ShareService.modes.map(\.title))
        share.target = self
        share.action = #selector(shareChanged(_:))
        share.setAccessibilityLabel("Share link")
        let setting = ShareSetting(page?.share)
        share.selectItem(at: ShareService.modeIndex(setting))
        share.isEnabled = SyncController.shared.isSignedIn
        share.toolTip = SyncController.shared.isSignedIn ? nil : "Sign in to sync (Settings) to share pages"
        // The link is the control: click it to copy (`LinkCapsule`).
        capsule.onCopy = { [weak self] in self?.copyLink() }
        let edit = NSButton(title: "Edit…", target: self, action: #selector(editLink))
        edit.controlSize = .small
        update.title = "Update"
        update.target = self
        update.action = #selector(updateSnapshot)
        update.controlSize = .small
        update.toolTip = "Upload the page as it is now"
        linkRow.setViews([capsule, edit, update], in: .leading)
        linkRow.spacing = 6
        showLink(setting)

        shareStatus.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        shareStatus.textColor = .secondaryLabelColor
        shareStatus.lineBreakMode = .byWordWrapping
        shareStatus.maximumNumberOfLines = 2
        statusObserver = NotificationCenter.default.addObserver(forName: ShareService.statusChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showStatus() }
        }
        let grid = NSGridView(views: [
            [formLabel("Font:"), font],
            [formLabel("Width:"), width],
            [formLabel("Share:"), share],
            [NSGridCell.emptyContentView, linkRow],
            [NSGridCell.emptyContentView, shareStatus],
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        width.widthAnchor.constraint(equalToConstant: 236).isActive = true
        font.widthAnchor.constraint(equalTo: width.widthAnchor).isActive = true
        linkRow.widthAnchor.constraint(equalTo: width.widthAnchor).isActive = true
        shareStatus.widthAnchor.constraint(equalTo: width.widthAnchor).isActive = true
        statusRow = grid.row(at: 4)
        showStatus()

        let stack = NSStackView(views: [grid, separator, focusRow, Self.separator(), stats])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        for v in stack.arrangedSubviews where v !== grid && v !== stats {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        install(stack)
    }

    private static func separator() -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        return b
    }

    /// A segment label drawn in a given font (template, so it follows the
    /// segment's selected/unselected text color).
    private static func textImage(_ s: String, font: NSFont) -> NSImage {
        let attributed = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.black])
        let size = attributed.size()
        let image = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { rect in
            attributed.draw(at: .zero)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = s
        return image
    }

    @objc private func fontChanged(_ sender: NSSegmentedControl) {
        PageSettings.set(pageId, font: sender.selectedSegment == 1 ? .newYork : .sfPro)
    }

    @objc private func widthChanged(_ sender: NSSegmentedControl) {
        PageSettings.set(pageId, width: PageWidth.allCases[sender.selectedSegment])
    }

    @objc private func focusChanged(_ sender: NSSwitch) {
        window?.toggleFocusMode(sender)
    }

    // MARK: - Share

    private let capsule = LinkCapsule()
    private let linkRow = NSStackView()
    private let update = NSButton()
    /// "Couldn’t update…" / "Waiting for…" under the link (`ShareService.statusText`).
    private let shareStatus = NSTextField(wrappingLabelWithString: "")
    private var statusRow: NSGridRow?
    private var statusObserver: (any NSObjectProtocol)?

    isolated deinit {
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver) }
    }

    private func showStatus() {
        let text = ShareSetting(page?.share).flatMap { ShareService.shared.statusText($0.slug) }
        shareStatus.stringValue = text ?? ""
        statusRow?.isHidden = text == nil
    }

    /// Screenshots (`-BitShow copylink`): the link row as for a shared page, and its capsule right after a copy.
    func showLinkForChecks(copied: Bool) {
        showLink(ShareSetting(mode: .live, slug: "on-writing-slowly"))
        view.layoutSubtreeIfNeeded()
        if copied { capsule.checkShowCopied() }
    }

    private func showLink(_ setting: ShareSetting?) {
        linkRow.isHidden = setting == nil
        update.isHidden = setting?.mode != .snapshot
        if let setting {
            capsule.link = ShareService.displayLink(setting.slug)
        }
    }

    @objc private func shareChanged(_ sender: NSPopUpButton) {
        let id = pageId, mode = ShareService.modes[sender.indexOfSelectedItem].mode
        let before = ShareService.modeIndex(ShareSetting(page?.share))
        Task { @MainActor in
            do {
                showLink(try await ShareService.shared.setMode(mode, for: id))
                showStatus()
            } catch {
                sender.selectItem(at: before)
                if let window = view.window { _ = await NSAlert(error: error).beginSheetModal(for: window) }
            }
        }
    }

    private func copyLink() {
        guard let slug = ShareSetting(page?.share)?.slug, let url = ShareService.url(slug) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    @objc private func updateSnapshot() {
        let id = pageId
        update.isEnabled = false
        Task { @MainActor in
            try? await ShareService.shared.publish(id)
            update.isEnabled = true
        }
    }

    /// A link you choose instead of the random one (letters, digits, `-`).
    @objc private func editLink() {
        guard let current = ShareSetting(page?.share), let host = view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Edit Link"
        alert.informativeText = "\(ShareService.displayLink("…")) — 3 to 64 letters, digits or hyphens. Anyone with the link can open the page; a short word is easy to guess."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: current.slug)
        field.allowsWritingTools = false
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let id = pageId
        alert.beginSheetModal(for: host) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let slug = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard ShareSetting.isValid(slug) else { NSSound.beep(); return }
            Task { @MainActor in
                do {
                    try await ShareService.shared.setSlug(slug, for: id)
                    self?.showLink(ShareSetting(mode: current.mode, slug: slug))
                } catch {
                    let a = NSAlert(error: error)
                    a.messageText = "Couldn’t use that link"
                    a.informativeText = error.localizedDescription
                    a.beginSheetModal(for: host, completionHandler: nil)
                }
            }
        }
    }
}

/// Page icon: a system color and, optionally, a symbol from a curated list (Q-P).
/// Neither SDK has a symbol picker, so this follows Reminders' list-icon
/// popover: one row of color swatches, then a grid of symbols, both on the
/// same column grid, and a "Reset" button for the defaults.
final class IconPickerViewController: FittingPopoverViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let pageId: String
    private var colorButtons: [NSButton] = []
    private let collection = NSCollectionView()
    private var symbol: String?
    private var color: String?

    private static let columns = 8
    private static let cell: CGFloat = 28
    private static let gap: CGFloat = 2
    private static var gridWidth: CGFloat { CGFloat(columns) * cell + CGFloat(columns - 1) * gap }

    init(pageId: String) {
        self.pageId = pageId
        let page = App.store.page(pageId)
        symbol = page?.icon
        color = page?.iconColor
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var defaultSymbol: String { PageIcon.defaultSymbol(pageId) }

    override func loadView() {
        // Colors: the default tint, then the 13 system colors, in two rows of
        // seven that span the grid's width exactly.
        let colors: [IconColor?] = [nil] + IconColor.allCases
        let rows = stride(from: 0, to: colors.count, by: 7).map { Array(colors[$0..<min($0 + 7, colors.count)]) }
        let swatches = NSStackView()
        swatches.orientation = .vertical
        swatches.spacing = 4
        swatches.alignment = .leading
        for rowColors in rows {
            let row = NSStackView()
            row.distribution = .equalSpacing
            for c in rowColors {
                let b = NSButton(image: swatch(c, selected: c?.rawValue == color), target: self, action: #selector(pickColor(_:)))
                b.isBordered = false
                b.imagePosition = .imageOnly
                b.tag = c.map { IconColor.allCases.firstIndex(of: $0)! + 1 } ?? 0
                b.toolTip = c?.name ?? "Default"
                b.setAccessibilityLabel(c.map { "\($0.name) color" } ?? "Default color")
                row.addArrangedSubview(b)
                colorButtons.append(b)
            }
            row.widthAnchor.constraint(equalToConstant: Self.gridWidth).isActive = true
            swatches.addArrangedSubview(row)
        }

        let layout = NSCollectionViewGridLayout()
        layout.minimumItemSize = NSSize(width: Self.cell, height: Self.cell)
        layout.maximumItemSize = NSSize(width: Self.cell, height: Self.cell)
        layout.minimumInteritemSpacing = Self.gap
        layout.minimumLineSpacing = Self.gap
        layout.maximumNumberOfColumns = Self.columns
        collection.collectionViewLayout = layout
        collection.register(SymbolItem.self, forItemWithIdentifier: SymbolItem.id)
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.backgroundColors = [.clear]
        collection.setAccessibilityLabel("Symbols")
        let lines = (PageSymbols.curated.count + Self.columns - 1) / Self.columns
        let scroll = NSScrollView()
        scroll.documentView = collection
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(equalToConstant: Self.gridWidth),
            scroll.heightAnchor.constraint(equalToConstant: CGFloat(lines) * Self.cell + CGFloat(lines - 1) * Self.gap),
        ])

        let separator = NSBox()
        separator.boxType = .separator
        let reset = NSButton(title: "Reset", target: self, action: #selector(resetIcon(_:)))
        reset.controlSize = .small
        reset.toolTip = "Default icon and color"
        let footer = NSStackView(views: [NSView(), reset])

        let stack = NSStackView(views: [swatches, separator, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(10, after: scroll)
        for v in [separator, footer] { v.widthAnchor.constraint(equalToConstant: Self.gridWidth).isActive = true }
        install(stack, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        DispatchQueue.main.async { [weak self] in self?.selectCurrentSymbol() }
    }

    private func swatch(_ c: IconColor?, selected: Bool) -> NSImage {
        let fill = c?.platformColor ?? .controlAccentColor
        let size: CGFloat = 22
        // A filled circle; the selected one gets a ring outside it (Reminders).
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let dot = rect.insetBy(dx: 4, dy: 4)
            fill.setFill()
            NSBezierPath(ovalIn: dot).fill()
            if selected {
                // Reminders' ring: 2 pt in the secondary label color, visible in dark too (S-16).
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
                ring.lineWidth = 2
                NSColor.secondaryLabelColor.setStroke()
                ring.stroke()
            }
            if c == nil {
                // "Default" follows the accent; mark it so it reads as automatic. On a light
                // accent (yellow, a light graphite) the "A" is dark, as white would vanish (S-15): the
                // light appearance's label color, since dark's `labelColor` is white again.
                let mark: NSColor = Self.luminance(fill) > 0.6 ? NSColor.black.withAlphaComponent(0.85) : .white
                let config = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold).applying(.init(paletteColors: [mark]))
                if let a = NSImage(systemSymbolName: "a", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                    a.draw(in: NSRect(x: rect.midX - a.size.width / 2, y: rect.midY - a.size.height / 2,
                                      width: a.size.width, height: a.size.height))
                }
            }
            return true
        }
    }

    /// WCAG relative luminance of `color` as it resolves now (drawing runs in the view's appearance).
    private static func luminance(_ color: NSColor) -> CGFloat {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    private func selectCurrentSymbol() {
        let current = symbol ?? defaultSymbol
        if let i = PageSymbols.curated.firstIndex(of: current) {
            collection.selectionIndexPaths = [IndexPath(item: i, section: 0)]
        }
    }

    private func save() {
        PageIcon.save(pageId: pageId, symbol: symbol, color: color)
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
        item.configure(symbol: name, tint: IconColor.platformColor(color))
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let i = indexPaths.first?.item else { return }
        symbol = PageSymbols.curated[i]
        save()
    }
}

/// One symbol cell: a circle that fills on selection (Reminders' list icons).
final class SymbolItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("symbol")
    private let image = NSImageView()
    private var tint: NSColor?

    override func loadView() {
        let box = FillView()
        image.translatesAutoresizingMaskIntoConstraints = false
        image.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        box.addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: box.centerYAnchor),
        ])
        view = box
        imageView = image
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        view.layer?.cornerRadius = view.bounds.height / 2
    }

    func configure(symbol: String, tint: NSColor?) {
        self.tint = tint
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)
        update()
    }

    private func update() {
        let color = tint ?? .controlAccentColor
        (view as? FillView)?.fill = isSelected ? color : nil
        image.contentTintColor = isSelected ? .white : (tint ?? .secondaryLabelColor)
    }

    override var isSelected: Bool { didSet { update() } }
}

/// A layer filled with a color that follows light and dark: the fill is
/// resolved in `updateLayer`, which runs again when the appearance changes.
private final class FillView: NSView {
    var fill: NSColor? { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = fill?.cgColor
    }
}
