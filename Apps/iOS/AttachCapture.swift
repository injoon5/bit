import UIKit
import PencilKit
import VisionKit
import BitKit
import BitTextKit

// The attach menu's camera, scanner and drawing (ideas 2E). Each result is stored as a blob and
// goes in as a line of its own, like a photo from the library. The camera asks for permission
// only when Take Photo or Scan Document is chosen (the system asks on first use).
extension FormattingBarHost {

    /// Take Photo: the stock camera; the photo goes in as a JPEG.
    func takePhoto() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        screen?.present(picker, animated: true)
    }

    /// Scan Document: the stock scanner; one page goes in as an image, several as one PDF.
    func scanDocument() {
        guard VNDocumentCameraViewController.isSupported else { return }
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = self
        screen?.present(scanner, animated: true)
    }

    /// Drawing: a PencilKit canvas; Done puts the drawing in as a PNG that keeps its strokes.
    func newDrawing() {
        guard let textView else { return }
        guard let screen else { return }
        DrawingController.present(nil, on: screen) { [weak textView] line in
            textView?.named("Insert Drawing") { textView?.insertAttachmentLines([line]) }
        }
    }

    /// Stored captures → lines, as one undo step.
    fileprivate func insert(_ files: [(Data, String, String)], name: String) {
        guard let textView, !files.isEmpty else { return }
        Task { @MainActor in
            var lines: [String] = []
            for (data, mime, file) in files {
                if let line = await AttachmentServices.store(data, mime: mime, name: file) { lines.append(line) }
            }
            if !lines.isEmpty { textView.named(name) { textView.insertAttachmentLines(lines) } }
        }
    }
}

extension FormattingBarHost: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let image = info[.originalImage] as? UIImage, let jpeg = image.jpegData(compressionQuality: 0.85) else { return }
        insert([(jpeg, "image/jpeg", "Photo.jpg")], name: "Take Photo")
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) }
}

extension FormattingBarHost: VNDocumentCameraViewControllerDelegate {
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        controller.dismiss(animated: true)
        let pages = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
        if pages.count == 1, let jpeg = pages[0].jpegData(compressionQuality: 0.8) {
            insert([(jpeg, "image/jpeg", "Scan.jpg")], name: "Scan Document")
        } else if !pages.isEmpty {
            insert([(Self.pdf(pages), "application/pdf", "Scan.pdf")], name: "Scan Document")
        }
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { controller.dismiss(animated: true) }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
        controller.dismiss(animated: true)
    }

    /// Scanned pages as one PDF, each page the size of its image at 72 dpi-ish (long side 842 pt, A4).
    static func pdf(_ pages: [UIImage]) -> Data {
        UIGraphicsPDFRenderer(bounds: .zero).pdfData { ctx in
            for image in pages {
                let scale = 842 / max(image.size.width, image.size.height, 1)
                let rect = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
                ctx.beginPage(withBounds: rect, pageInfo: [:])
                image.draw(in: rect)
            }
        }
    }
}

/// A full-screen PencilKit canvas with the system tool picker. It's drawn in the light
/// appearance whatever the system's, and saved as drawn (dark strokes on white), so what's
/// on the canvas is what the page shows in light and in dark mode. The strokes travel inside
/// the PNG (`DrawingImage`) so Edit Drawing opens them again.
final class DrawingController: UIViewController, PKCanvasViewDelegate {
    private let canvas = PKCanvasView()
    private let toolPicker = PKToolPicker()
    private let start: PKDrawing?
    private let save: (Data) -> Void

    init(drawing: PKDrawing?, save: @escaping (Data) -> Void) {
        start = drawing
        self.save = save
        super.init(nibName: nil, bundle: nil)
        title = drawing == nil ? "Drawing" : "Edit Drawing"
    }

    /// The canvas over `screen`, on `drawing` (nil: a new one); `done` gets the stored image's
    /// markdown line.
    static func present(_ drawing: PKDrawing?, on screen: UIViewController, done: @escaping (String) -> Void) {
        let sheet = DrawingController(drawing: drawing) { png in
            Task { @MainActor in
                if let line = await AttachmentServices.store(png, mime: "image/png", name: "Drawing.png") { done(line) }
            }
        }
        let nav = UINavigationController(rootViewController: sheet)
        nav.modalPresentationStyle = .fullScreen
        screen.present(nav, animated: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        navigationController?.overrideUserInterfaceStyle = .light
        view.backgroundColor = .white
        canvas.backgroundColor = .white
        canvas.isOpaque = true
        canvas.drawingPolicy = .anyInput
        canvas.alwaysBounceVertical = true
        canvas.delegate = self
        if let start { canvas.drawing = start }
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(canvas)
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.finish() })
        navigationItem.rightBarButtonItem?.isEnabled = start != nil
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        toolPicker.setVisible(true, forFirstResponder: canvas)
        toolPicker.addObserver(canvas)
        canvas.becomeFirstResponder()
        // Room below the strokes to keep drawing.
        canvas.contentSize = CGSize(width: canvas.bounds.width, height: max(canvas.bounds.height, canvas.drawing.bounds.maxY + 200))
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        navigationItem.rightBarButtonItem?.isEnabled = !canvasView.drawing.strokes.isEmpty
    }

    /// `-BitShow drawing`: `drawing` drawn, then Done.
    func checkDone(_ drawing: PKDrawing) {
        canvas.drawing = drawing
        finish()
    }

    private func finish() {
        let drawing = canvas.drawing
        guard !drawing.strokes.isEmpty, let png = Self.png(drawing, width: canvas.bounds.width) else { return dismiss(animated: true) }
        save(png)
        dismiss(animated: true)
    }

    /// The drawing as a PNG the canvas's width (strokes keep their place for the next edit),
    /// from just above its top stroke to just below its last, on white, with its strokes inside.
    static func png(_ drawing: PKDrawing, width: CGFloat) -> Data? {
        let b = drawing.bounds
        let rect = CGRect(x: min(0, b.minX - 16), y: max(0, b.minY - 24),
                          width: max(width, b.maxX + 16) - min(0, b.minX - 16), height: b.height + 48)
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            let strokes = drawing.image(from: rect, scale: 2)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.opaque = true
            image = UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: rect.size))
                strokes.draw(in: CGRect(origin: .zero, size: rect.size))
            }
        }
        guard let data = image?.pngData() else { return nil }
        return DrawingImage.embed(drawing.dataRepresentation(), in: data)
    }
}
