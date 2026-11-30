import Cocoa

/// One Settings tab: rows in sections inside a scroll view, so every tab
/// shares the window's one height and a long tab scrolls instead of resizing
/// the window.
@MainActor
class BasePrefsViewController: NSViewController {
    private let stackView = NSStackView()

    override func loadView() {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScrollElasticity = .none
        // The page already starts below the title bar band; the automatic
        // inset would push it down a second time.
        scrollView.automaticallyAdjustsContentInsets = false

        let documentView = PrefsFlippedView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = PrefsMetrics.sectionSpacing
        documentView.addSubview(stackView)

        let clipView = scrollView.contentView
        NSLayoutConstraint.activate([
            documentView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: clipView.trailingAnchor),
            documentView.topAnchor.constraint(equalTo: clipView.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: PrefsMetrics.sideInset),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -PrefsMetrics.sideInset),
            stackView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: PrefsMetrics.pageTopInset),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -PrefsMetrics.pageBottomInset),
        ])

        view = scrollView
        setupUI()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupValues()
    }

    // MARK: - Hooks for subclasses
    @objc func setupUI() {}
    @objc func setupValues() {}

    /// The height this tab needs without scrolling; the window takes the
    /// tallest tab's.
    var contentHeight: CGFloat {
        _ = view
        return PrefsMetrics.pageTopInset + stackView.fittingSize.height + PrefsMetrics.pageBottomInset
    }

    /// Groups each section into a rounded `cardSurface` card over `background`,
    /// with inset hairlines between rows inside a card, matching MiaoYanMobile.
    func addSections(_ sections: [[NSView]]) {
        for rows in sections where !rows.isEmpty {
            append(PrefsSectionCardView(rows: rows))
        }
    }

    private func append(_ view: NSView) {
        stackView.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
    }

    /// Restarts MiaoYan to apply a change that only takes effect at launch.
    @objc func restartToApply(_ sender: Any?) {
        UserDefaultsManagement.isFirstLaunch = true
        DispatchQueue.main.asyncAfter(deadline: .now() + UIDelay.short) {
            AppDelegate.relaunchApp()
        }
    }

    func makeRestartButton() -> PrefsPillButton {
        let button = PrefsPillButton(title: I18n.str("Restart"), target: self, action: #selector(restartToApply(_:)))
        button.isHidden = true
        return button
    }
}

private final class PrefsFlippedView: NSView {
    override var isFlipped: Bool { true }
}
