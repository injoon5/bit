import UIKit
import BitKit
import BitTextKit

/// The page's "Aa" sheet: two font
/// tiles that preview themselves (like Books' themes), the width as a
/// segmented control, the counts as a footnote, and a sheet exactly that tall.
final class PageSettingsSheet: UIViewController, FittingSheet {
    private let pageId: String
    private let text: String
    private var fontTiles: [UIButton] = []
    private let content = UIStackView()
    private(set) var fittingHeight: CGFloat = 300

    init(pageId: String, text: String) {
        self.pageId = pageId
        self.text = text
        super.init(nibName: nil, bundle: nil)
        title = "Page"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The sheet's opaque page background (`makeSheetOpaque`).
        view.backgroundColor = nil
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let page = App.store.page(pageId)
        let current = page?.font == PageFont.newYork.rawValue ? PageFont.newYork : .sfPro

        let tiles = UIStackView()
        tiles.axis = .horizontal
        tiles.spacing = 12
        tiles.distribution = .fillEqually
        for font in [PageFont.sfPro, .newYork] {
            let base = UIFont.systemFont(ofSize: 34, weight: .regular)
            let face = font == .newYork ? (base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 34) } ?? base) : base
            var config = UIButton.Configuration.gray()
            config.attributedTitle = AttributedString("Aa", attributes: AttributeContainer([.font: face]))
            // Each face's name in that face: "New York" in New York (the owner's note).
            let footnote = UIFont.preferredFont(forTextStyle: .footnote)
            let nameFont = font == .newYork ? (footnote.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: footnote.pointSize) } ?? footnote) : footnote
            config.attributedSubtitle = AttributedString(font.title, attributes: AttributeContainer([.font: nameFont]))
            config.titleAlignment = .center
            config.titlePadding = 2
            config.cornerStyle = .large
            config.contentInsets = .init(top: 12, leading: 8, bottom: 10, trailing: 8)
            let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.pick(font) })
            b.configurationUpdateHandler = { [weak self] button in
                guard let self else { return }
                let selected = button.tag == 1
                var c = button.configuration
                c?.background.strokeColor = selected ? .tintColor : .clear
                c?.background.strokeWidth = selected ? 2 : 0
                c?.baseForegroundColor = .label
                button.configuration = c
                _ = self
            }
            b.tag = font == current ? 1 : 0
            b.accessibilityLabel = font.title
            b.accessibilityTraits = font == current ? [.button, .selected] : .button
            fontTiles.append(b)
            tiles.addArrangedSubview(b)
        }

        let width = UISegmentedControl(items: PageWidth.allCases.map(\.title))
        width.selectedSegmentIndex = PageWidth.allCases.firstIndex { $0.rawValue == (page?.width ?? PageWidth.standard.rawValue) } ?? 1
        width.addAction(UIAction { [pageId] action in
            let c = action.sender as! UISegmentedControl
            PageSettings.set(pageId, width: PageWidth.allCases[c.selectedSegmentIndex])
        }, for: .valueChanged)

        // Share, as one inset card: the mode (a stock pop-up), the
        // link with Copy, then Share / Edit Link / Update. A caption says what
        // the mode means.
        let setting = ShareSetting(page?.share)
        let signedIn = SyncController.shared.isSignedIn
        let shareIndex = ShareService.modeIndex(setting)
        let share = UIButton(configuration: .plain())
        share.showsMenuAsPrimaryAction = true
        share.changesSelectionAsPrimaryAction = true
        share.menu = UIMenu(children: ShareService.modes.enumerated().map { i, choice in
            UIAction(title: choice.title, state: i == shareIndex ? .on : .off) { [weak self] _ in
                guard let self else { return }
                let id = self.pageId
                Task { @MainActor in
                    do {
                        self.showLink(try await ShareService.shared.setMode(choice.mode, for: id))
                    } catch {
                        self.showLink(ShareSetting(App.store.page(id)?.share))
                        let a = UIAlertController(title: "Couldn’t Change Sharing", message: error.localizedDescription, preferredStyle: .alert)
                        a.addAction(UIAlertAction(title: "OK", style: .default))
                        self.present(a, animated: true)
                    }
                }
            }
        })
        share.isEnabled = signedIn
        share.configuration?.contentInsets = .init(top: 6, leading: 8, bottom: 6, trailing: 0)
        share.accessibilityLabel = "Share link"
        share.setContentHuggingPriority(.required, for: .horizontal)
        let shareLabel = UILabel()
        shareLabel.text = "Share Link"
        shareLabel.font = .preferredFont(forTextStyle: .body)
        let modeRow = row([shareLabel, UIView(), share])

        // The link is the control: tap it to copy (`LinkCapsule`).
        capsule.onCopy = { [weak self] in
            guard let self, let slug = ShareSetting(App.store.page(self.pageId)?.share)?.slug, let url = ShareService.url(slug) else { return }
            UIPasteboard.general.url = url
        }
        let linkLine = row([capsule])
        linkLine.directionalLayoutMargins = .init(top: 8, leading: 12, bottom: 8, trailing: 12)

        func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
            var c = UIButton.Configuration.plain()
            c.title = title
            c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline))
            c.imagePadding = 6
            c.contentInsets = .zero
            c.titleTextAttributesTransformer = .init { var a = $0; a.font = .preferredFont(forTextStyle: .subheadline); return a }
            return UIButton(configuration: c, primaryAction: UIAction { _ in run() })
        }
        let send = action("Share", "square.and.arrow.up") { [weak self] in
            guard let self, let slug = ShareSetting(App.store.page(self.pageId)?.share)?.slug, let url = ShareService.url(slug) else { return }
            let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = self.linkSection
            self.present(vc, animated: true)
        }
        let edit = action("Edit Link", "pencil") { [weak self] in self?.editLink() }
        let update = action("Update", "arrow.clockwise") { [weak self] in
            guard let self else { return }
            let id = self.pageId
            Task { try? await ShareService.shared.publish(id) }
        }
        updateButton = update
        let actions = UIStackView(arrangedSubviews: [send, edit, update])
        actions.distribution = .fillEqually
        let actionLine = row([actions])

        linkSection.axis = .vertical
        linkSection.addArrangedSubview(separator())
        linkSection.addArrangedSubview(linkLine)
        linkSection.addArrangedSubview(separator())
        linkSection.addArrangedSubview(actionLine)
        let card = UIStackView(arrangedSubviews: [modeRow, linkSection])
        card.axis = .vertical
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        caption.font = .preferredFont(forTextStyle: .footnote)
        caption.textColor = .secondaryLabel
        caption.numberOfLines = 0
        let shareGroup = UIStackView(arrangedSubviews: [card, captionWrap])
        shareGroup.axis = .vertical
        shareGroup.spacing = 6
        captionWrap.addSubview(caption)
        caption.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            caption.topAnchor.constraint(equalTo: captionWrap.topAnchor),
            caption.bottomAnchor.constraint(equalTo: captionWrap.bottomAnchor),
            caption.leadingAnchor.constraint(equalTo: captionWrap.leadingAnchor, constant: 16),
            caption.trailingAnchor.constraint(equalTo: captionWrap.trailingAnchor, constant: -16),
        ])
        showLink(setting)
        // A failed or waiting share update shows under the link as it changes.
        statusObserver = NotificationCenter.default.addObserver(forName: ShareService.statusChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.showLink(ShareSetting(App.store.page(self.pageId)?.share))
            }
        }

        // Counts: characters, words and reading time, as figures (the Mac's Aa has the same).
        func figure(_ f: PageText.Stats.Figure) -> UIView {
            let number = UILabel()
            number.text = f.value
            number.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold)
            let label = UILabel()
            label.text = f.label
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            let v = UIStackView(arrangedSubviews: [number, label])
            v.axis = .vertical
            v.alignment = .center
            v.spacing = 1
            return v
        }
        let stats = UIStackView(arrangedSubviews: PageText.stats(text).figures.map(figure))
        stats.spacing = 36
        let statsLine = UIStackView(arrangedSubviews: [UIView(), stats, UIView()])
        statsLine.distribution = .equalCentering

        content.axis = .vertical
        content.spacing = 20
        content.addArrangedSubview(tiles)
        content.addArrangedSubview(width)
        content.addArrangedSubview(shareGroup)
        content.addArrangedSubview(statsLine)
        content.setCustomSpacing(12, after: tiles)
        content.setCustomSpacing(24, after: shareGroup)
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            content.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    /// A 44 pt row inside the share card (16 pt insets).
    private func row(_ views: [UIView]) -> UIStackView {
        let r = UIStackView(arrangedSubviews: views)
        r.alignment = .center
        r.spacing = 8
        r.isLayoutMarginsRelativeArrangement = true
        r.directionalLayoutMargins = .init(top: 0, leading: 16, bottom: 0, trailing: 16)
        r.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return r
    }

    /// A hairline inset like a list's.
    private func separator() -> UIView {
        let wrap = UIView()
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(line)
        NSLayoutConstraint.activate([
            wrap.heightAnchor.constraint(equalToConstant: 1 / 3),
            line.topAnchor.constraint(equalTo: wrap.topAnchor),
            line.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 16),
            line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
        ])
        return wrap
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = content.frame.maxY + 12
        if abs(height - fittingHeight) > 1 {
            fittingHeight = height
            refit()
        }
    }

    // MARK: - Share

    private let capsule = LinkCapsule()
    private let linkSection = UIStackView()
    private let caption = UILabel()
    private let captionWrap = UIView()
    private var updateButton: UIButton?

    /// Screenshots (`-BitShow copylink`): the link row as for a shared page, and its capsule right after a copy.
    func showLinkForChecks(copied: Bool) {
        showLink(ShareSetting(mode: .live, slug: "on-writing-slowly"))
        view.layoutIfNeeded()
        if copied { capsule.show(copied: true) }
    }

    private var statusObserver: (any NSObjectProtocol)?

    isolated deinit {
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver) }
    }

    private func showLink(_ setting: ShareSetting?) {
        linkSection.isHidden = setting == nil
        updateButton?.isHidden = setting?.mode != .snapshot
        if let setting { capsule.link = ShareService.displayLink(setting.slug) }
        let meaning: String = switch setting?.mode {
        case nil: "Only you can see this page."
        case .snapshot: "Anyone with the link sees the page as it was when you shared it. Update publishes your changes."
        case .live: "Anyone with the link sees the page as it is now. It follows your edits within a few seconds."
        }
        var text = SyncController.shared.isSignedIn ? meaning : "Sign in to sync in Settings to share pages."
        if let setting, let status = ShareService.shared.statusText(setting.slug) { text += "\n" + status }
        caption.text = text
        view.setNeedsLayout()
    }

    /// Your own link instead of the random one; checked on the server first.
    private func editLink() {
        guard let current = ShareSetting(App.store.page(pageId)?.share) else { return }
        let alert = UIAlertController(title: "Edit Link", message: "3 to 64 letters, digits or hyphens. A short word is easy to guess.", preferredStyle: .alert)
        alert.addTextField { $0.text = current.slug; $0.autocapitalizationType = .none; $0.autocorrectionType = .no; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self] _ in
            guard let self else { return }
            let slug = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            let id = self.pageId
            Task { @MainActor in
                do {
                    guard ShareSetting.isValid(slug) else { throw SyncError.server(400) }
                    try await ShareService.shared.setSlug(slug, for: id)
                    self.showLink(ShareSetting(mode: current.mode, slug: slug))
                } catch {
                    let a = UIAlertController(title: "Couldn’t use that link", message: ShareSetting.isValid(slug) ? error.localizedDescription
                                              : "Use 3 to 64 letters, digits or hyphens.", preferredStyle: .alert)
                    a.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(a, animated: true)
                }
            }
        })
        present(alert, animated: true)
    }

    private func pick(_ font: PageFont) {
        for b in fontTiles {
            b.tag = b.accessibilityLabel == font.title ? 1 : 0
            b.accessibilityTraits = b.tag == 1 ? [.button, .selected] : .button
            b.setNeedsUpdateConfiguration()
        }
        PageSettings.set(pageId, font: font)
    }
}
