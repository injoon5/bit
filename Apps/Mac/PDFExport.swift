import AppKit
import PDFKit
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// File ▸ Export as PDF… and File ▸ Print… (M3): pick a print template with a
/// live preview of this page, then the standard save panel or print panel.
/// The choice is remembered on the page (synced).
enum PDFExport {
    enum Action { case export, print }

    static func run(_ action: Action, pageId: String?, markdown: String, font: PageFont, from window: NSWindow?) {
        guard let window else { return }
        let sheet = PrintSheetController(action: action, pageId: pageId, markdown: markdown, font: font)
        window.contentViewController?.presentAsSheet(sheet)
    }
}

final class PrintSheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let action: PDFExport.Action
    private let pageId: String?
    private let markdown: String
    private let font: PageFont
    private let templates = PrintTemplate.allCases
    private var selected: PrintTemplate
    private var fonts: [PrintTemplate: PrintFont] = [:]
    private let fontControl = NSSegmentedControl(labels: PrintFont.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private var cacheKey: String { "\(selected.rawValue):\(currentFont.rawValue)" }
    private let table = NSTableView()
    private let preview = NSImageView()
    private let paper = NSView()
    private let pages = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var renderTask: Task<Void, Never>?
    private var fontRow: NSView?

    private var pageFont: PageFont { font }
    private var currentFont: PrintFont { fonts[selected] ?? PDFRendering.font(PrintChoice(template: selected), pageFont: pageFont) }

    private func syncFontControl() {
        fontRow?.isHidden = !selected.hasFontChoice
        fontControl.selectedSegment = PrintFont.allCases.firstIndex(of: currentFont) ?? 0
    }

    @objc private func fontChanged(_ sender: NSSegmentedControl) {
        fonts[selected] = PrintFont.allCases[sender.selectedSegment]
        render()
    }
    private var cache: [String: Data] = [:]

    init(action: PDFExport.Action, pageId: String?, markdown: String, font: PageFont) {
        self.action = action
        self.pageId = pageId
        self.markdown = markdown
        self.font = font
        let choice = PDFRendering.choice(for: pageId.flatMap { App.store.page($0) })
        selected = choice.template
        super.init(nibName: nil, bundle: nil)
        if let f = choice.font { fonts[choice.template] = f }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let title = NSTextField(labelWithString: action == .export ? "Export as PDF" : "Print")
        title.font = .systemFont(ofSize: NSFont.systemFontSize + 2, weight: .semibold)

        let column = NSTableColumn(identifier: .init("t"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 40
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(confirm(_:))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant: 250).isActive = true

        // The page, on paper: white with a soft shadow, in both appearances.
        paper.wantsLayer = true
        paper.layer?.backgroundColor = NSColor.white.cgColor
        paper.shadow = { let s = NSShadow(); s.shadowBlurRadius = 8; s.shadowOffset = NSSize(width: 0, height: -2)
                         s.shadowColor = NSColor.black.withAlphaComponent(0.25); return s }()
        paper.translatesAutoresizingMaskIntoConstraints = false
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        paper.addSubview(preview)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        paper.addSubview(spinner)
        pages.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pages.textColor = .secondaryLabelColor
        fontControl.target = self
        fontControl.action = #selector(fontChanged(_:))
        fontControl.segmentDistribution = .fillEqually
        // Each segment in its own face, like the Aa popover.
        fontControl.setLabel(PrintFont.sans.title, forSegment: 0)
        fontControl.setLabel(PrintFont.serif.title, forSegment: 1)
        let fontLabel = NSTextField(labelWithString: "Font:")
        let fontRow = NSStackView(views: [fontLabel, fontControl])
        fontRow.spacing = 8
        fontControl.widthAnchor.constraint(equalToConstant: 200).isActive = true
        self.fontRow = fontRow
        let previewColumn = NSStackView(views: [paper, pages, fontRow])
        previewColumn.orientation = .vertical
        previewColumn.spacing = 10

        let row = NSStackView(views: [scroll, previewColumn])
        row.alignment = .top
        row.spacing = 20

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let ok = NSButton(title: action == .export ? "Export…" : "Print…", target: self, action: #selector(confirm(_:)))
        ok.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), cancel, ok])

        let stack = NSStackView(views: [title, row, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        buttons.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: 20 + 250 + 20 + 300 + 20).isActive = true
        NSLayoutConstraint.activate([
            paper.widthAnchor.constraint(equalToConstant: 300),
            paper.heightAnchor.constraint(equalToConstant: (300 * 297 / 210).rounded()),
            preview.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            preview.topAnchor.constraint(equalTo: paper.topAnchor),
            preview.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: paper.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: paper.centerYAnchor),
            scroll.heightAnchor.constraint(equalTo: paper.heightAnchor),
        ])
        view = stack
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        table.reloadData()
        let i = templates.firstIndex(of: selected) ?? 0
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
        syncFontControl()
        render()
    }

    // MARK: - List

    func numberOfRows(in tableView: NSTableView) -> Int { templates.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let t = templates[row]
        let name = NSTextField(labelWithString: t.title)
        name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let summary = NSTextField(labelWithString: t.summary)
        summary.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        let stack = NSStackView(views: [name, summary])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        let cell = NSTableCellView()
        cell.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        cell.setAccessibilityLabel("\(t.title), \(t.summary)")
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard table.selectedRow >= 0 else { return }
        selected = templates[table.selectedRow]
        syncFontControl()
        render()
    }

    // MARK: - Preview

    private var choice: PrintChoice {
        PrintChoice(template: selected, font: selected.hasFontChoice ? currentFont : nil)
    }

    private func options(_ c: PrintChoice) -> TypstRenderer.Options {
        PDFRendering.options(for: pageId.flatMap { App.store.page($0) }, choice: c, pageFont: font)
    }

    private func render() {
        renderTask?.cancel()
        let c = choice, key = cacheKey
        if let pdf = cache[key] { show(pdf); return }
        spinner.startAnimation(nil)
        renderTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = try? await PDFRendering.render(markdown: markdown, options: options(c))
            guard !Task.isCancelled, let pdf = result?.pdf else { return }
            cache[key] = pdf
            if cacheKey == key { show(pdf) }
        }
    }

    private func show(_ pdf: Data) {
        spinner.stopAnimation(nil)
        preview.image = PDFRendering.thumbnail(pdf, width: 600)
        let n = PDFDocument(data: pdf)?.pageCount ?? 0
        pages.stringValue = n == 1 ? "1 page, A4" : "\(n) pages, A4"
    }

    // MARK: - Actions

    @objc private func cancel(_ sender: Any?) { dismiss(nil) }

    @objc private func confirm(_ sender: Any?) {
        let c = choice, key = cacheKey
        let window = view.window?.sheetParent
        // Remember the template, and the font only if it differs from the page's own.
        var stored = c
        if let f = c.font, f == PDFRendering.font(PrintChoice(template: c.template), pageFont: font) { stored.font = nil }
        if let pageId, App.store.page(pageId)?.printTemplate != stored.stored {
            Task { try? await App.store.setPrintTemplate(pageId, stored.stored) }
        }
        dismiss(nil)
        Task { @MainActor in
            do {
                let pdf: Data
                if let cached = cache[key] { pdf = cached } else { pdf = try await PDFRendering.render(markdown: markdown, options: options(c)).pdf }
                switch action {
                case .export: export(pdf, from: window)
                case .print: print(pdf, from: window)
                }
            } catch {
                if let window { _ = await NSAlert(error: error).beginSheetModal(for: window) }
            }
        }
    }

    private func export(_ pdf: Data, from window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(window?.title ?? "Untitled").pdf"
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            try? pdf.write(to: url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: write) } else { write(panel.runModal()) }
    }

    private func print(_ pdf: Data, from window: NSWindow?) {
        guard let doc = PDFDocument(data: pdf) else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.paperName = NSPrinter.PaperName("A4")
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        guard let op = doc.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: true) else { return }
        op.jobTitle = window?.title ?? "bit"
        if let window { op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) } else { op.run() }
    }
}
