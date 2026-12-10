import SwiftUI
import UniformTypeIdentifiers
import CoreImage
import CoreImage.CIFilterBuiltins
import BitKit
#if os(iOS)
import UIKit
import VisionKit
import AVFoundation
#else
import AppKit
#endif

/// Settings ▸ Sync's sheets: the recovery code (once), Add Device (a pairing
/// QR code) and joining from another device's code (scan on iPhone, paste on
/// either).

/// A self-hosted server's recovery code, shown once after a setup or recovery code.
struct RecoveryCodeSheet: View {
    let code: String
    let server: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(code)
                        .font(.title3.monospaced())
                        .textSelection(.enabled)
                    Button(copied ? "Copied" : "Copy Recovery Code") {
                        Pasteboard.copy(code, secret: true)
                        copied = true
                    }
                } header: {
                    Text(server)
                } footer: {
                    Text("This is the only time the recovery code is shown. Keep it somewhere safe, away from your devices: if you lose every device, it’s the only way back to the notes on this server. It works once, then bit shows a new one.")
                }
            }
            .formStyle(.grouped)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Recovery Code")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .interactiveDismissDisabled()
        #if os(macOS)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

/// Add Device: a QR code for the new device to scan, and its link to copy.
struct AddDeviceSheet: View {
    let model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var link: PairingLink?
    @State private var expires: Date?
    @State private var failed = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                #if os(macOS)
                // Side by side: the sheet must fit inside the Settings window, which is only as tall as the pane.
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        code
                        VStack(alignment: .leading, spacing: 12) {
                            Text(footer)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            copyButton
                        }
                    }
                    .padding(.vertical, 4)
                }
                #else
                Section {
                    HStack {
                        Spacer()
                        code
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    copyButton
                } footer: {
                    Text(footer)
                }
                #endif
            }
            .formStyle(.grouped)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Add Device")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            // A server's pairing code dies after its 10 minutes: a fresh one replaces it then.
            while !Task.isCancelled {
                do {
                    let made = try await model.pairingLink()
                    link = made.link
                    expires = made.expires
                    copied = false
                } catch {
                    failed = true
                    return
                }
                guard let expires else { return }
                do { try await Task.sleep(for: .seconds(max(1, expires.timeIntervalSinceNow))) } catch { return }
            }
        }
        #if os(macOS)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    private var code: some View {
        Group {
            if let link, let image = QRCode.image(link.url.absoluteString) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    // A white quiet zone, so a camera reads it in Dark Mode too.
                    .padding(QRCode.side / 16)
                    .background(.white, in: .rect(cornerRadius: 8))
            } else if failed {
                Text("Couldn’t make a pairing code. Check your connection, then try again.")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(width: QRCode.side, height: QRCode.side)
    }

    @ViewBuilder private var copyButton: some View {
        if let link {
            Button(copied ? "Copied" : "Copy Pairing Link") {
                Pasteboard.copy(link.url.absoluteString, secret: true)
                copied = true
            }
        }
    }

    private var footer: String {
        let how = "On the new device, open bit, choose Settings > Sync, then Scan Pairing Code. On a Mac, copy the link and choose Paste Pairing Link."
        guard let link else { return how }
        switch link {
        case .server:
            let when = expires.map { " It works once, until \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
            return how + when + " The new device gets its own token, which you can remove under Devices."
        case .local:
            return how + " Paired devices sync directly when they’re near each other. Anyone with this code can sync with your notes, so show it only to your own devices."
        }
    }
}

/// Joins from another device's Add Device: its QR code (iPhone camera) or its pasted link.
struct JoinSheet: View {
    let model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var found: PairingLink?
    /// A link to another local-only vault than this device's: asked first.
    @State private var replacing: PairingLink?

    var body: some View {
        NavigationStack {
            Form {
                #if os(iOS)
                QRScanSection { payload in
                    guard found == nil, let link = PairingLink(payload) else { return }
                    found = link
                    ask(link)
                }
                #endif
                Section {
                    TextField("Pairing link", text: $text, prompt: Text("bit://pair?…"), axis: .vertical)
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    if let error = model.error {
                        Text(error).foregroundStyle(.red)
                    }
                } footer: {
                    Text("Or choose Copy Pairing Link on the other device, then paste it here.")
                }
            }
            .formStyle(.grouped)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Join Another Device")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") { if let link = PairingLink(text) { ask(link) } }
                        .disabled(model.busy || PairingLink(text) == nil)
                }
            }
        }
        .onAppear { model.error = nil }
        .confirmationDialog("Replace this device’s pairing?", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil; found = nil } }),
                            titleVisibility: .visible, presenting: replacing) { link in
            Button("Replace", role: .destructive) { Task { await join(link) } }
        } message: { _ in
            Text("This device stops syncing with the devices it’s paired with now, and syncs with the one that showed this code instead. Your notes stay.")
        }
        #if os(macOS)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    private func ask(_ link: PairingLink) {
        if SyncController.shared.replacesLocalVault(link) { replacing = link } else { Task { await join(link) } }
    }

    private func join(_ link: PairingLink) async {
        if await model.join(link) { dismiss() } else { found = nil }
    }
}

enum QRCode {
    #if os(macOS)
    static let side: CGFloat = 150
    #else
    static let side: CGFloat = 220
    #endif

    /// A QR code for `text`, one pixel per module (scale it up without smoothing).
    static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Settings ▸ Change Address: the same server at another address (a custom domain).
struct ChangeAddressSheet: View {
    let model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $address, prompt: Text("bit.example.com"))
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    if let error = model.error {
                        Text(error).foregroundStyle(.red)
                    }
                } footer: {
                    Text("The server this device is signed in to, at another address. This device keeps its token and its notes.")
                }
            }
            .formStyle(.grouped)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Change Address")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change") { Task { if await model.changeAddress(address) { dismiss() } } }
                        .disabled(model.busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .onAppear { model.error = nil }
        #if os(macOS)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

/// Copying text for the user. `secret` (a recovery code, a token, a pairing link): this device
/// only, and on iPhone gone after two minutes.
enum Pasteboard {
    static func copy(_ s: String, secret: Bool = false) {
        #if os(macOS)
        let board = NSPasteboard.general
        board.prepareForNewContents(with: secret ? .currentHostOnly : [])
        board.setString(s, forType: .string)
        // nspasteboard.org: clipboard managers don't keep it.
        if secret { board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
        #else
        if secret {
            UIPasteboard.general.setItems([[UTType.plainText.identifier: s]],
                                          options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
        } else {
            UIPasteboard.general.string = s
        }
        #endif
    }
}

#if os(iOS)
/// Join's camera row: the scanner once camera access is allowed, else one row saying the camera is
/// off, with Open Settings. As Apple's "Scanning data with the camera" lays it out
/// (https://developer.apple.com/documentation/visionkit/scanning-data-with-the-camera): check
/// `isSupported` and `isAvailable` (false without camera access), start scanning once the
/// scanner is on screen, and handle `dataScanner(_:becameUnavailableWithError:)`.
struct QRScanSection: View {
    let onFound: (String) -> Void
    private enum Camera { case asking, on, off }
    @State private var camera = Camera.asking

    var body: some View {
        if DataScannerViewController.isSupported {
            Section {
                switch camera {
                case .asking:
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                case .on:
                    QRScanner(onFound: onFound, onUnavailable: { camera = .off })
                        .frame(height: 300)
                        .listRowInsets(EdgeInsets())
                case .off:
                    Text("Camera access is off")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            } footer: {
                Text(camera == .off ? "Allow camera access in Settings to scan the code, or paste the link below."
                                    : "Point the camera at the code from Add Device on your other device.")
            }
            .task {
                // The permission prompt first: `isAvailable` is false until access is granted.
                let allowed = switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized: true
                case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
                default: false
                }
                camera = allowed && DataScannerViewController.isAvailable ? .on : .off
            }
        }
    }
}

/// VisionKit's live QR scanner, in a container that starts it once on screen and stops it when it leaves.
struct QRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    let onUnavailable: () -> Void

    func makeUIViewController(context: Context) -> ScannerHost {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                isHighlightingEnabled: true)
        let coordinator = context.coordinator
        scanner.delegate = coordinator
        return ScannerHost(scanner: scanner, onUnavailable: { coordinator.onUnavailable() })
    }

    func updateUIViewController(_ host: ScannerHost, context: Context) {
        context.coordinator.onFound = onFound
        context.coordinator.onUnavailable = onUnavailable
    }

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound, onUnavailable: onUnavailable) }

    final class ScannerHost: UIViewController {
        let scanner: DataScannerViewController
        let onUnavailable: () -> Void

        init(scanner: DataScannerViewController, onUnavailable: @escaping () -> Void) {
            self.scanner = scanner
            self.onUnavailable = onUnavailable
            super.init(nibName: nil, bundle: nil)
        }

        @MainActor required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            do { try scanner.startScanning() } catch { onUnavailable() }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            scanner.stopScanning()
        }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onFound: (String) -> Void
        var onUnavailable: () -> Void
        init(onFound: @escaping (String) -> Void, onUnavailable: @escaping () -> Void) {
            self.onFound = onFound
            self.onUnavailable = onUnavailable
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let payload = code.payloadStringValue { onFound(payload) }
            }
        }

        /// Camera access turned off, or the camera taken away (`ScanningUnavailable`).
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onUnavailable()
        }
    }
}
#endif
