import Cocoa

@MainActor
class AboutViewController: NSViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        updateAppearance()

        if let dictionary = Bundle.main.infoDictionary,
            let ver = dictionary["CFBundleShortVersionString"] as? String
        {
            versionLabel.stringValue = "\(I18n.str("Version")) \(ver)"
            versionLabel.isSelectable = true
        }
        addLinks()
    }

    private func addLinks() {
        guard let copyright = view.subviews.compactMap({ $0 as? NSTextField }).min(by: { $0.frame.minY < $1.frame.minY }) else { return }
        let mobile = link("MiaoYan for iPhone and iPad", action: #selector(AppDelegate.openMobileApp(_:)))
        let licenses = link("Open Source Licenses", action: #selector(AppDelegate.showOpenSourceLicenses(_:)))
        let links = NSStackView(views: [mobile, licenses])
        links.spacing = 16
        // Keep the storyboard width, even when both titles are long in translation.
        if links.fittingSize.width > view.bounds.width - 32 {
            links.orientation = .vertical
            links.alignment = .centerX
            links.spacing = 4
        }
        links.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(links)
        NSLayoutConstraint.activate([
            links.topAnchor.constraint(equalTo: copyright.bottomAnchor, constant: 6),
            links.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        ])
        preferredContentSize = NSSize(width: view.bounds.width, height: view.bounds.height + 10 + links.fittingSize.height)
    }

    private func link(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: I18n.str(title), target: NSApp.delegate, action: action)
        button.isBordered = false
        button.focusRingType = .none
        button.attributedTitle = NSAttributedString(
            string: button.title, attributes: [.foregroundColor: Theme.brand, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        return button
    }

    private var appearanceObservation: NSKeyValueObservation?

    override func viewDidAppear() {
        super.viewDidAppear()
        if appearanceObservation == nil {
            appearanceObservation = view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.updateAppearance()
                }
            }
        }
        updateAppearance()
    }

    private func updateAppearance() {
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.panelBackgroundColor.resolvedColor(for: view.effectiveAppearance).cgColor

        for case let label as NSTextField in view.subviews {
            label.textColor = label.stringValue == "MiaoYan" ? Theme.textColor : Theme.secondaryTextColor
        }
    }

    @IBOutlet var versionLabel: NSTextField!
}
