import UIKit
import BitKit
import BitTextKit

final class EditorViewController: UIViewController {

    let page: SidebarPage
    let textView = BitTextView(theme: .iPhone)

    init(page: SidebarPage) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        if let font = LaunchOptions.current.font { setFont(font) }
        textView.load(page.text?() ?? "# \(page.title)\n")

        // M0: a stock pull-down menu. M1 replaces it with the "Aa" sheet (PLAN §1).
        let fontMenu = UIMenu(title: "Font", options: .displayInline, children: PageFont.allCases.map { font in
            UIAction(title: font == .sfPro ? "SF Pro" : "New York",
                     state: textView.engine.theme.font == font ? .on : .off) { [weak self] _ in self?.setFont(font) }
        })
        let export = UIAction(title: "Export as PDF", image: UIImage(systemName: "doc.richtext")) { [weak self] _ in
            self?.exportPDF()
        }
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), menu: UIMenu(children: [fontMenu, export]))
        navigationItem.rightBarButtonItems = [aa]

        let options = LaunchOptions.current
        if options.exportPDF != nil {
            Task { await PDFRendering.runFromLaunchArgument(font: options.font ?? .newYork) }
        }
        if !options.bench.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                await IOSBench(editor: self).run(options.bench)
            }
        }
    }

    func setFont(_ font: PageFont) {
        var theme = textView.engine.theme
        theme.font = font
        textView.engine.theme = theme
    }

    func exportPDF() {
        PDFExport.run(markdown: textView.text, font: textView.engine.theme.font, from: self)
    }
}
