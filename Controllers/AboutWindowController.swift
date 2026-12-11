import Cocoa
import CoreImage

@MainActor
class AboutWindowController: NSWindowController, NSWindowDelegate {
    override func windowDidLoad() {
        super.windowDidLoad()
        window?.delegate = self
        window?.title = I18n.str("About")
        window?.styleMask.remove(.miniaturizable)
        window?.styleMask.remove(.resizable)
        window?.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window?.standardWindowButton(.zoomButton)?.isHidden = true
        window?.backgroundColor = Theme.panelBackgroundColor
        window?.center()
    }
}

/// Compact QR-code companion guide opened from General Settings and About so
/// Mac users can scan straight to the iPhone/iPad App Store page and verify
/// whether their current notes folder is already in iCloud Drive.
@MainActor
final class MobileSyncWindowController: NSWindowController {
    private let contentController = MobileSyncViewController()

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 464, height: 412),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = I18n.str("MiaoYan for iPhone and iPad")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.Settings.background
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.contentViewController = contentController
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        contentController.refreshSyncStatus()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
final class MobileSyncViewController: NSViewController {
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private var appearanceObservation: NSKeyValueObservation?
    private lazy var openICloudButton = PrefsPillButton(
        title: I18n.str("Open iCloud Drive"), target: self, action: #selector(openICloudDrive(_:)))

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 464, height: 412))
        root.wantsLayer = true
        self.view = root
        buildLayout(in: root)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if appearanceObservation == nil {
            appearanceObservation = view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.updateColors()
                }
            }
        }
        refreshSyncStatus()
        updateColors()
    }

    override func cancelOperation(_ sender: Any?) {
        view.window?.close()
    }

    func refreshSyncStatus() {
        let inICloud = Self.isStorageInICloud(path: UserDefaultsManagement.storagePath)
        if inICloud {
            statusLabel.stringValue = I18n.str("Your notes are already in iCloud Drive. Open the same folder on iPhone to sync right away.")
            openICloudButton.isHidden = true
        } else {
            statusLabel.stringValue = I18n.str("Move your notes folder into iCloud Drive so iPhone and iPad can open the same files.")
            openICloudButton.isHidden = false
        }
    }

    nonisolated static func isStorageInICloud(path: String?) -> Bool {
        guard let path, !path.isEmpty else { return false }
        return path.contains("/Library/Mobile Documents/")
    }

    nonisolated static func makeQRCodeImage(for urlString: String, size: CGFloat = 156) -> NSImage? {
        guard let data = urlString.data(using: .utf8),
            let filter = CIFilter(name: "CIQRCodeGenerator")
        else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, floor(size * 2 / max(output.extent.width, 1)))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }

    private func buildLayout(in root: NSView) {
        let title = NSTextField(labelWithString: I18n.str("MiaoYan for iPhone and iPad"))
        title.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        title.textColor = Theme.Settings.primaryText
        title.alignment = .center

        let subtitle = NSTextField(wrappingLabelWithString: I18n.str("Scan with iPhone Camera to install from the App Store"))
        subtitle.font = NSFont.systemFont(ofSize: 12.5)
        subtitle.textColor = Theme.Settings.secondaryText
        subtitle.alignment = .center

        let qrCard = NSView()
        qrCard.translatesAutoresizingMaskIntoConstraints = false
        qrCard.wantsLayer = true
        qrCard.layer?.cornerRadius = 14
        qrCard.layer?.backgroundColor = NSColor.white.cgColor
        qrCard.layer?.borderWidth = 0.5
        qrCard.layer?.borderColor = NSColor(white: 0, alpha: 0.08).cgColor

        let qrView = NSImageView()
        qrView.translatesAutoresizingMaskIntoConstraints = false
        qrView.imageScaling = .scaleProportionallyUpOrDown
        qrView.image = Self.makeQRCodeImage(for: AppDelegate.mobileAppURL?.absoluteString ?? "https://apps.apple.com/app/miaoyan/id6759252269")
        qrCard.addSubview(qrView)

        statusLabel.font = NSFont.systemFont(ofSize: 12.5)
        statusLabel.textColor = Theme.Settings.primaryText
        statusLabel.alignment = .center

        let reassurance = NSTextField(wrappingLabelWithString: I18n.str("Keep using this Mac app as-is. Your Markdown files, images and pins stay untouched."))
        reassurance.font = NSFont.systemFont(ofSize: 11.5)
        reassurance.textColor = Theme.Settings.secondaryText
        reassurance.alignment = .center

        let storeButton = PrefsPillButton(title: I18n.str("Open in App Store"), target: self, action: #selector(openStorePage(_:)))
        let buttonRow = NSStackView(views: [openICloudButton, storeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10

        let stack = NSStackView(views: [title, subtitle, qrCard, statusLabel, reassurance, buttonRow])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(16, after: subtitle)
        stack.setCustomSpacing(16, after: qrCard)
        stack.setCustomSpacing(16, after: reassurance)
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            qrView.widthAnchor.constraint(equalToConstant: 148),
            qrView.heightAnchor.constraint(equalToConstant: 148),
            qrView.topAnchor.constraint(equalTo: qrCard.topAnchor, constant: 12),
            qrView.bottomAnchor.constraint(equalTo: qrCard.bottomAnchor, constant: -12),
            qrView.leadingAnchor.constraint(equalTo: qrCard.leadingAnchor, constant: 12),
            qrView.trailingAnchor.constraint(equalTo: qrCard.trailingAnchor, constant: -12),

            statusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 408),
            reassurance.widthAnchor.constraint(lessThanOrEqualToConstant: 408),

            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 34),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -24),
        ])
        refreshSyncStatus()
        updateColors()
    }

    private func updateColors() {
        view.layer?.backgroundColor = Theme.Settings.background.resolvedColor(for: view.effectiveAppearance).cgColor
    }

    @objc private func openStorePage(_ sender: Any?) {
        guard let url = AppDelegate.mobileAppURL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openICloudDrive(_ sender: Any?) {
        let docs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if FileManager.default.fileExists(atPath: docs.path) {
            NSWorkspace.shared.open(docs)
        } else {
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
        }
    }
}
