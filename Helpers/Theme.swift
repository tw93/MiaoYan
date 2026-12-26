import Cocoa
import Foundation

@MainActor
enum Theme {
    typealias Color = NSColor
    private static let noTintProminenceRawValue = 1

    /// The two animation lengths, both eased out: feedback on the control
    /// under the pointer, and a change to what the window shows (panels,
    /// disclosure, collapse, a window appearing).
    @MainActor
    enum Motion {
        static let feedback: TimeInterval = 0.12
        static let change: TimeInterval = 0.25
        /// Shorter on purpose: switching notes in preview waits for this
        /// fade-out before loading, so it is a load gate more than an effect.
        static let previewFade: TimeInterval = 0.08
        static var curve: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeOut) }
        /// Reduce Motion in System Settings. Replaced in tests.
        static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

        static func duration(_ base: TimeInterval) -> TimeInterval {
            reducesMotion() ? 0 : base
        }
    }

    /// The sidebar wordmark in LXGW WenKai Medium, 妙言 and MiaoYan alike: the
    /// Latin name was upright Charter until the maintainer picked WenKai's own
    /// letters from Charter Bold and two WenKai sizes rendered on the phone
    /// head (2026-11-18), so the two names read as one lockup. Charter stays
    /// for a Latin title the cut has no letters for. 妙言 came first
    /// (maintainer, 2026-11-15, from four rendered beside the
    /// system, Kaiti and TsangerJinKai folder labels). Source Han Serif, used
    /// from 2026-10-26, read stiff beside a kaiti interface font; WenKai's
    /// brush strokes match the bird and sit with serif, kaiti and sans labels
    /// alike. Medium is the face's heaviest weight (its Screen cut draws the
    /// same ink), so the outlines are thickened 6 units a side, 18% more ink,
    /// the maintainer's pick of three (2026-11-15). `MiaoYanMark.ttf` is a
    /// two-glyph cut (2.7 KB of the 25.8 MB face), renamed as the OFL asks of
    /// a modified copy, loaded without registering so it never shows up in
    /// the font menus. Its Latin letters (M, i, a, o, Y, n) are thickened
    /// 14 units a side, where WenKai's thin Latin strokes match 妙言's weight
    /// (the maintainer's pick of 6, 14 and 22 rendered); the cut is 4 KB.
    static func brandWordmarkFont(for title: String, size: CGFloat) -> NSFont? {
        if let mark = brandMarkDescriptor {
            let font = CTFontCreateWithFontDescriptor(mark, size, nil)
            let isMark = title.unicodeScalars.contains { !$0.isASCII }
            if isMark || font.covers(title) { return font as NSFont }
        }
        return NSFont(name: "Charter-Roman", size: size)
    }

    /// Tracking for 妙言 in the mark face. WenKai's 妙 runs to the edge of
    /// its em and 言 opens on the left, so set solid (the phone) or at the
    /// labels' 0.02em (the Mac) the two read jammed; 0.08em was the
    /// maintainer's pick of 0.02, 0.08 and 0.14 (2026-11-15), and 0.12em came
    /// with the larger lockup, where 0.08 read tight (2026-11-18). Nil for the
    /// Latin name, which keeps its own tracking.
    static func brandWordmarkTrackingEm(for title: String) -> CGFloat? {
        title.unicodeScalars.contains(where: { !$0.isASCII }) && brandMarkDescriptor != nil ? 0.12 : nil
    }

    private static let brandMarkDescriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "MiaoYanMark", withExtension: "ttf"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return CTFontManagerCreateFontDescriptorFromData(data as CFData)
    }()

    /// Shared layout metrics for the list / sidebar surfaces. Seeded with the
    /// values we actively tune so future tweaks have one home instead of
    /// scattered literals. Editor and preferences internals keep their own
    /// constants for now (different subsystems, different values).
    enum Metrics {
        /// A folder row's disclosure chevron, the family's row chevron (Yado `rowChevron`).
        static let rowChevron: CGFloat = 10
        /// Corner radius for the rounded selection pill (sidebar and note list rows).
        static let selectionCornerRadius: CGFloat = 8
        /// Corner radius for a layer floating over the page (find bar, image preview).
        /// One radius for every floating layer: toasts, the find bar, the
        /// image preview and the preview's TOC panel (`tocbot.css`, 10px).
        static let floatingCornerRadius: CGFloat = 10
        /// Horizontal inset of the selection pill from the row edge.
        static let selectionInsetH: CGFloat = 6
        /// Vertical inset of the selection pill from the row edge.
        static let selectionInsetV: CGFloat = 3
        /// Split widths below this are treated as collapsed.
        static let collapsedSplitWidthEpsilon: CGFloat = 1
        /// Project sidebar snap point when dragging toward the closed state.
        static let sidebarCollapseSnapWidth: CGFloat = 86
        /// Smallest useful note-list width. Below this the list shows clipped
        /// dates and titles instead of a usable column.
        static let noteListMinimumWidth: CGFloat = 220
        /// Note-list snap point when dragging toward the closed state.
        static let noteListCollapseSnapWidth: CGFloat = 180
        /// Standard sidebar rows keep icon and label on the same Auto Layout
        /// center. Text drawing is nudged separately to account for CJK ink.
        static let sidebarStandardIconOffsetY: CGFloat = 0
        static let sidebarLabelOffsetY: CGFloat = 0
        /// Measured on 2x captures of the selected row (2026-11-06): 1.5 put
        /// a chosen face's CJK ink level with the folder icon (TsangerJinKai02
        /// 0.25pt low), but the system face, the default since 2026-10-11,
        /// sat 2pt low with it, so the system face takes none. It was written
        /// as -0.5, which the label's frame held at 0 until the frame gained
        /// room on 2026-11-11; 0 is what the approved captures show.
        static let sidebarStandardLabelVerticalNudge: CGFloat = 1.5
        static let sidebarSystemFaceLabelVerticalNudge: CGFloat = 0

        static func sidebarLabelVerticalNudge(for font: NSFont?) -> CGFloat {
            let systemName = NSFont.systemFont(ofSize: font?.pointSize ?? 14).fontName
            return font?.fontName == systemName ? sidebarSystemFaceLabelVerticalNudge : sidebarStandardLabelVerticalNudge
        }
        /// MiaoYan's ink centres 1.75pt under the bird's, next to 妙言's 1.5:
        /// the maintainer's pick of 0.75, 1.75 and 2.75 rendered in Charter
        /// (2026-11-18). WenKai's letters sit 0.5pt lower in the line than
        /// Charter's, so the nudge is -0.5 (2x capture: 0.25pt under at -2,
        /// 2.25 at 0). Two points smaller with the 24pt bird (2026-11-19) it
        /// sat at 3.5, and 2 at -2.25, so -2.5.
        static let sidebarBrandLabelVerticalNudge: CGFloat = -2.5
        static let sidebarBrandIconOffsetY: CGFloat = -3.5
        /// 妙言 sits differently in its line than Charter's MiaoYan, so the
        /// Chinese lockup has its own pair: the bird level with the folder
        /// rows' rhythm and the wordmark's ink centre a point and a half below
        /// the bird's (maintainer, 2026-10-26). Moving the mark from Source Han
        /// Serif to LXGW WenKai dropped its ink 2.5pt, measured on a 2x
        /// capture (centre 3.5px under the bird before, 8.5px after), so the
        /// nudge went from 5 to 2.5 (2026-11-15). The wordmark two points
        /// larger (2026-11-18) rose by 2pt, so the nudge went to 4.5, and two
        /// points smaller again (2026-11-19) back to 2.5.
        static let sidebarBrandMarkLabelVerticalNudge: CGFloat = 2.5
        static let sidebarBrandMarkIconOffsetY: CGFloat = -0.5
        /// How far the lockup sits below its old 52pt row, and how much more
        /// room the row keeps under it. The larger lockup of 2026-11-18 (a
        /// 26pt bird, the wordmark four points over the labels) sits 30pt
        /// under the traffic lights and 30pt over All Notes' ink, the
        /// maintainer's pick of 30 and 32 rendered; 32 pushed the folders a
        /// further 4pt down and the lockup 4.7pt under the first note title.
        /// Before, a 5pt drop with no extra room gave 27 over and 28.5 under,
        /// and 23.5pt over it read cramped (2026-11-06). Two points smaller
        /// (a 24pt bird, 2026-11-19) the lockup left a point more each side,
        /// so the row is 2pt shorter and the gaps read 30 again.
        static let sidebarBrandDrop: CGFloat = 9
        static let sidebarBrandRoomBelow: CGFloat = 2.5
        /// MiaoYan in Charter with its bird sits 3pt higher in the row than
        /// 妙言 does, so with the same drop it stood 23.5pt under the traffic
        /// lights and 29pt over All Notes, and read cramped at the top
        /// (maintainer, 2026-11-17; the 2026-11-06 drop was measured on 妙言
        /// only). These 3pt bring it to 26.5 over and 26 under, 妙言's gaps.
        static let sidebarBrandLatinDrop: CGFloat = 3
        /// Right-side gutter so long note titles truncate before the pane edge.
        /// The visible gutter inside the selection pill varies by title because
        /// truncation snaps to whole glyphs (CJK chars are ~14pt), so this is
        /// tuned to center that spread near the ~12pt left padding rather than
        /// to a single exact value.
        static let noteListContentInset: CGFloat = 30
    }

    /// The main window's text greys are Settings' warm Ink, not the system's cool label greys.
    static var textColor: Color {
        return Ink.primary
    }

    static var secondaryTextColor: Color {
        // Tertiary: secondary Ink reads
        // nearly as dark as the titles.
        return Ink.tertiary
    }

    static var backgroundColor: Color {
        NSColor(named: "mainBackground") ?? .windowBackgroundColor
    }

    static var usesModernSystemChrome: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    static var windowChromeBackgroundColor: Color {
        return usesModernSystemChrome ? .windowBackgroundColor : backgroundColor
    }

    static var paneBackgroundColor: Color {
        return backgroundColor
    }

    static var editorSurfaceBackgroundColor: Color {
        return backgroundColor
    }

    static var selectionBackgroundColor: Color {
        return NSColor(named: "selectionBackground") ?? .selectedTextBackgroundColor
    }

    static var sidebarSelectionBackgroundColor: Color {
        guard usesModernSystemChrome else {
            return selectionBackgroundColor
        }

        return Color(name: nil) { appearance in
            if appearance.isDark {
                return Color(srgbRed: 0x30 / 255.0, green: 0x2F / 255.0, blue: 0x2D / 255.0, alpha: 1.0)
            }

            return Color(srgbRed: 0xE8 / 255.0, green: 0xE6 / 255.0, blue: 0xDC / 255.0, alpha: 1.0)
        }
    }

    static var sidebarSelectionStrokeColor: Color {
        return .clear
    }

    /// The faint outline of controls that sit on the page (the search
    /// field, toasts). Lines that divide the window use `columnHairline`.
    static var hairlineColor: Color {
        .separatorColor.withAlphaComponent(0.10)
    }

    /// The one line that divides the window: between
    /// columns, between the editor and preview in split mode, and across
    /// panels such as version history. Warm ink at 7% on the paper tone,
    /// white at 7% in dark (maintainer, 2026-09-28). The system separator grey
    /// it replaced read cool on paper and too bright in dark.
    nonisolated static let columnHairline = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.07)

    /// The line between two notes in the list. It is half the thickness of
    /// a column line (one device pixel) and inset at both ends, and at the
    /// column line's 7% it could hardly be seen, so it is the same ink at
    /// 13% (maintainer's pick of 10, 13 and 16, 2026-11-16). That is the
    /// light value only: a white line at 13% on the dark paper glares, so
    /// dark stays near the column line at 6.5% (maintainer's pick of 13, 9
    /// and 6.5, 2026-11-17).
    nonisolated static let noteRowHairline = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.13, darkAlpha: 0.065)

    /// Fills a divider: the paper first, then the hairline over it, so its
    /// alpha reads the same over any backing. A clear colour (a hidden
    /// divider) is the paper alone: a split view keeps a collapsed pane's
    /// divider strip, and left undrawn it showed the window's white backing
    /// as a 1pt line down the window's left edge (2026-11-17).
    static func fillDivider(_ rect: NSRect, color: NSColor, appearance: NSAppearance?) {
        let line = color.resolvedColor(for: appearance)
        if line.alphaComponent < 1 {
            backgroundColor.resolvedColor(for: appearance).setFill()
            rect.fill()
        }
        guard line.alphaComponent > 0 else { return }
        line.setFill()
        rect.fill(using: .sourceOver)
    }

    /// The one shadow, for layers that float over the page (the find bar,
    /// and the preview's TOC panel in `tocbot.css`), heavier on a dark
    /// surface where a light one would not read.
    enum FloatingShadow {
        static func apply(to layer: CALayer?, onDarkSurface dark: Bool) {
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = dark ? 0.3 : 0.1
            layer?.shadowRadius = dark ? 8 : 6
            layer?.shadowOffset = NSSize(width: 0, height: dark ? -2 : -1.5)
        }
    }

    /// Kami's warm text greys, read by the main window and the Settings window
    /// alike: primary to read, secondary for supporting text, tertiary for
    /// meta and icons. Primary is the product sites' 长石灰 `#363433`;
    /// `#141413` read too black on the paper. In dark it is `#E9E6DF`,
    /// 13.5:1 on the paper, the maintainer's pick of three set side by
    /// side in Clam on 2026-11-28 and the same value there: `#F2F0EA`
    /// (14.8:1) glared over a page, and `#D6D1C7` (11:1), the ink the
    /// iPhone, the widgets and the share sheet read in, was dim on a Mac.
    enum Ink {
        static let primary = dynamic(0x363433, 0xE9E6DF)
        static let secondary = dynamic(0x504E49, 0xB5B1A7)
        static let tertiary = dynamic(0x6B6A64, 0x98958D)
    }

    /// The warm paper every column and window sits on.
    nonisolated static let paper = dynamic(0xFDFCF9, 0x1E1D1B)
    /// MiaoYan green, lifted in dark mode.
    nonisolated static let brand = dynamic(0x1C5D33, 0x54C59F)
    /// The editor's other find matches: MiaoYan green, 18% light and 22% dark
    /// (maintainer's pick of three, 2026-11-06). Sand at 35% sat 1.07:1 on
    /// the paper and the matches could not be found by eye.
    nonisolated static let searchMatch = dynamic(0x1C5D33, 0x54C59F, lightAlpha: 0.18, darkAlpha: 0.22)
    /// Version history's preview: a line the version added, the find
    /// match's green but fainter, since whole lines are tinted, and a line
    /// it rewrote, the editor's bold gold (`html`) at the same weight. At 10%
    /// the green read as a cool grey on the paper.
    nonisolated static let versionAddedLine = dynamic(0x1C5D33, 0x54C59F, lightAlpha: 0.14, darkAlpha: 0.18)
    nonisolated static let versionRewrittenLine = dynamic(0x9A7400, 0xDAAE76, lightAlpha: 0.14, darkAlpha: 0.16)
    /// Inline `==highlight==` wash in the editor, matching the preview's warm
    /// amber paper mark rather than fluorescent yellow.
    nonisolated static let editorHighlightFill = dynamic(0xE8B931, 0xDAAE76, lightAlpha: 0.26, darkAlpha: 0.22)

    /// The Settings window's colours: the main window's warm paper, Kami's warm
    /// greys and sand, and MiaoYan green for switches and actions. Opaque on
    /// purpose; a translucent settings surface reads like the rejected glass
    /// sidebar.
    @MainActor
    enum Settings {
        static let background = dynamic(0xF7F6F1, 0x1E1D1B)
        static let cardSurface = dynamic(0xFFFFFF, 0x282724)
        static let cardBorder = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.055)
        static let primaryText = Ink.primary
        static let secondaryText = Ink.secondary
        static let tertiaryText = Ink.tertiary
        static let tabTrack = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.06)
        static let tabSelection = dynamic(0xFFFFFF, 0x363531)
        static let tabSelectionBorder = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
        static let controlFill = dynamic(0xF3F1EB, 0xFFFFFF, darkAlpha: 0.075)
        static let controlHoverFill = dynamic(0xEAE7DF, 0xFFFFFF, darkAlpha: 0.11)
        static let switchOffFill = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.13, darkAlpha: 0.16)
        static let rowHairline = dynamic(0x1F1E1C, 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.055)
        static let accent = brand
    }

    static var panelBackgroundColor: Color {
        return backgroundColor
    }

    static var panelSecondaryBackgroundColor: Color {
        return Color(name: nil) { appearance in
            if appearance.isDark {
                return Color.white.withAlphaComponent(0.045)
            }

            return Color.black.withAlphaComponent(0.035)
        }
    }

    static var panelHairlineColor: Color {
        columnHairline
    }

    /// A colour that follows light and dark from two hex values.
    nonisolated static func dynamic(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return Color(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        }
    }

    /// The editor's body text and its quiet markup colour, Kaku's text and
    /// muted values (kaku/src/kaku_theme.rs). The highlight roles in the asset
    /// catalogue (`title`, `link`, `html`, `list`, `highlight`) carry Kaku's
    /// purple, teal and gold for the same reason: one palette across Kaku,
    /// Mole and MiaoYan.
    static var editorTextColor: Color {
        dynamic(0x403E3C, 0xD5D4D6)
    }

    static var editorMarkupColor: Color {
        dynamic(0x7A7872, 0x8E8B83)
    }

    /// HTML tags in the editor take the bold gold mixed toward the paper,
    /// 30% in light and 15% in dark (maintainer's pick, 2026-10-25). Code
    /// itself went back to Highlightr's colours on 2026-11-02.
    static var editorCodeColor: Color {
        dynamic(0xB89D4B, 0xBE9868)
    }

    static var titleColor: Color {
        NSColor(named: "title") ?? textColor
    }
    static var linkColor: Color {
        NSColor(named: "link") ?? textColor
    }
    static var listColor: Color {
        NSColor(named: "list") ?? textColor
    }
    static var htmlColor: Color {
        NSColor(named: "html") ?? textColor
    }
    static var underlineColor: Color {
        NSColor(named: "underlineColor") ?? .black
    }
    static var highlightColor: Color {
        NSColor(named: "highlight") ?? .systemBlue
    }

    static var accentColor: Color {
        NSColor(named: "accentColor") ?? .controlAccentColor
    }

    static var inactiveIconColor: Color {
        if usesModernSystemChrome {
            return .secondaryLabelColor
        }

        return NSColor(calibratedWhite: 0.53, alpha: 1.0)
    }

    static var sidebarActionColor: Color {
        return NSColor(named: "toolbarIcon") ?? .labelColor
    }

    static var selectionTextColor: Color {
        .selectedMenuItemTextColor
    }

    static var toastBackgroundColor: Color {
        NSColor(srgbRed: 0.145, green: 0.145, blue: 0.141, alpha: 1.0)
    }

    static var toastTextColor: Color {
        .white
    }

    /// Action label tint on the dark toast pill (matches dark-mode brand green).
    static var toastActionColor: Color {
        NSColor(srgbRed: 0x54 / 255.0, green: 0xC5 / 255.0, blue: 0x9F / 255.0, alpha: 1.0)
    }

    static var dividerColor: Color {
        if usesModernSystemChrome {
            return .separatorColor.withAlphaComponent(0.18)
        }

        return NSColor(named: "divider") ?? .separatorColor
    }

    static var splitDividerColor: Color {
        panelHairlineColor
    }

    static var previewDarkBackgroundColor: Color {
        NSColor(srgbRed: 0x1E / 255.0, green: 0x1D / 255.0, blue: 0x1B / 255.0, alpha: 1.0)
    }

    static func configureChromeIconButton(_ button: NSButton?) {
        guard let button else { return }

        button.imagePosition = .imageOnly
        button.image?.isTemplate = true

        guard usesModernSystemChrome else {
            button.isBordered = false
            button.bezelStyle = .texturedRounded
            return
        }

        if #available(macOS 26.0, *) {
            button.isBordered = false
            button.bezelStyle = .texturedRounded
            button.controlSize = .small
            button.showsBorderOnlyWhileMouseInside = false
            button.wantsLayer = true
            button.layer?.backgroundColor = NSColor.clear.cgColor
            setAppKitValue(noTintProminenceRawValue, forKey: "tintProminence", setter: "setTintProminence:", on: button)
            configureModernControlMetrics(button)
        }
    }

    static func configureModernControlMetrics(_ view: NSView?) {
        guard usesModernSystemChrome, let view else { return }
        if #available(macOS 26.0, *) {
            setAppKitValue(true, forKey: "prefersCompactControlSizeMetrics", setter: "setPrefersCompactControlSizeMetrics:", on: view)
        }
    }

    private static func setAppKitValue(_ value: Any, forKey key: String, setter: String, on object: NSObject) {
        guard object.responds(to: NSSelectorFromString(setter)) else { return }
        object.setValue(value, forKey: key)
    }
}

@MainActor
extension NSView {
    func applyMiaoYanPaneBackground() {
        wantsLayer = true
        let color = Theme.paneBackgroundColor.resolvedColor(for: effectiveAppearance)
        layer?.backgroundColor = color.cgColor
    }

    func fillMiaoYanPaneBackground(_ dirtyRect: NSRect) {
        Theme.paneBackgroundColor.resolvedColor(for: effectiveAppearance).setFill()
        dirtyRect.fill()
    }
}

/// Thin scroll bars everywhere, never the legacy track. With a mouse attached
/// macOS asks for the legacy style, and it resets every scroll view to it
/// when the pointing device or the setting changes while the app runs, so a
/// style set once at launch turned into thick tracks beside the note list and
/// the preview later (maintainer 2026-12-01). The scroll views are put back
/// on overlay after each such change, and every window is looked over as it
/// updates for ones made since. The preview's page draws its own scroll bars,
/// so `replacesLegacy` tells it to draw thin ones. A Mac set to show scroll
/// bars Always keeps them, since that is someone's own choice, as in Pake.
@MainActor
enum OverlayScrollers {
    static let didChange = Notification.Name("MiaoYanOverlayScrollersDidChange")
    private static var observers: [NSObjectProtocol] = []
    private static var lastPass: CFAbsoluteTime = 0

    /// The Show scroll bars setting of System Settings, Appearance.
    static var alwaysShown: Bool {
        UserDefaults.standard.string(forKey: "AppleShowScrollBars") == "Always"
    }

    /// The system would draw the legacy track here and the app does not.
    static var replacesLegacy: Bool {
        NSScroller.preferredScrollerStyle == .legacy && !alwaysShown
    }

    static func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { _ in
                // AppKit applies its own style after posting, so ours goes on the next turn.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        applyToAllWindows()
                        NotificationCenter.default.post(name: didChange, object: nil)
                    }
                }
            })
        observers.append(
            center.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    let now = CFAbsoluteTimeGetCurrent()
                    guard now - lastPass > 0.25 else { return }
                    lastPass = now
                    applyToAllWindows()
                }
            })
        applyToAllWindows()
    }

    static func applyToAllWindows() {
        guard !alwaysShown else { return }
        for window in NSApp.windows {
            if let root = window.contentView { apply(in: root) }
        }
    }

    static func apply(to scrollView: NSScrollView) {
        guard !alwaysShown else { return }
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
    }

    static func apply(in view: NSView) {
        guard !alwaysShown else { return }
        if let scrollView = view as? NSScrollView {
            apply(to: scrollView)
        }
        for child in view.subviews { apply(in: child) }
    }
}

@MainActor
enum MiaoYanAlert {
    /// A note title quoted in an alert, cut short so a long one cannot grow
    /// the alert past the screen and hide its buttons.
    nonisolated static func shortTitle(_ title: String, limit: Int = 80) -> String {
        title.count > limit ? String(title.prefix(limit)) + "\u{2026}" : title
    }

    static func make(
        message: String,
        informativeText: String? = nil,
        style: NSAlert.Style = .informational,
        buttons: [String],
        returnConfirms: Bool = true
    ) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = informativeText ?? ""
        alert.alertStyle = style
        // The bird alone on the paper, without the app icon's tile and shadow.
        if let bird = NSImage(named: "alertIcon") {
            alert.icon = bird
        }

        for title in buttons {
            alert.addButton(withTitle: title)
        }

        if let primaryButton = alert.buttons.first {
            primaryButton.keyEquivalent = returnConfirms ? "\r" : ""
        }
        if alert.buttons.count > 1, let cancelButton = alert.buttons.last {
            cancelButton.keyEquivalent = "\u{1b}"
        }

        return alert
    }

    /// Puts the alert on the app's paper: the title in the main window's primary
    /// ink instead of label black, and, on macOS 26, the paper over the
    /// grey glass the alert sits on. Views are found by their text and type,
    /// so if AppKit lays the alert out differently this simply does nothing.
    static func style(_ alert: NSAlert) {
        alert.layout()
        guard let content = alert.window.contentView else { return }
        makeRoomForLastLine(alert, in: content)
        var stack = [content]
        while let view = stack.popLast() {
            if let field = view as? NSTextField, field.stringValue == alert.messageText {
                // The title carries its own colour in its attributed string,
                // which wins over `textColor`.
                let title = NSMutableAttributedString(attributedString: field.attributedStringValue)
                title.addAttribute(.foregroundColor, value: Theme.Ink.primary, range: NSRange(location: 0, length: title.length))
                field.attributedStringValue = title
                field.textColor = Theme.Ink.primary
                break
            }
            stack.append(contentsOf: view.subviews)
        }
        // The glass is a sibling under the content; matching its corner keeps
        // the system's shape and shadow while the paper covers the grey.
        let cornerKey = "cornerRadius"
        guard
            let glass = content.superview?.subviews.first(where: { String(describing: type(of: $0)).contains("Glass") }),
            // KVC on a key the view lacks raises; a future glass class may not have it.
            glass.responds(to: NSSelectorFromString(cornerKey)),
            let radius = glass.value(forKey: cornerKey) as? CGFloat
        else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = Theme.paper.resolvedColor(for: alert.window.effectiveAppearance).cgColor
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
    }

    /// Some languages get an alert whose text is a fraction of a point wide
    /// (263.5 in French). AppKit measures it at that width and draws it at the
    /// whole point below, where a line that just fitted wraps and the last one
    /// is cut off. A trailing newline has AppKit lay out one line more.
    private static func makeRoomForLastLine(_ alert: NSAlert, in content: NSView) {
        var stack = [content]
        var short: Set<String> = []
        while let view = stack.popLast() {
            if let field = view as? NSTextField, losesLastLine(field) { short.insert(field.stringValue) }
            stack.append(contentsOf: view.subviews)
        }
        guard !short.isEmpty else { return }
        if short.contains(alert.messageText) { alert.messageText += "\n" }
        if short.contains(alert.informativeText) { alert.informativeText += "\n" }
        alert.layout()
    }

    static func losesLastLine(_ field: NSTextField) -> Bool {
        guard let cell = field.cell, cell.wraps, !field.stringValue.isEmpty else { return false }
        let drawn = NSRect(x: 0, y: 0, width: field.bounds.width.rounded(.down), height: .greatestFiniteMagnitude)
        return cell.cellSize(forBounds: drawn).height > field.bounds.height + 1
    }

    static func present(
        _ alert: NSAlert,
        for window: NSWindow?,
        completion: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        style(alert)
        if let window, window.isVisible {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    static func show(
        message: String,
        informativeText: String? = nil,
        style: NSAlert.Style = .informational,
        buttonTitle: String = I18n.str("OK"),
        for window: NSWindow? = NSApp.keyWindow ?? NSApp.mainWindow,
        completion: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {
        let alert = make(
            message: message,
            informativeText: informativeText,
            style: style,
            buttons: [buttonTitle]
        )
        present(alert, for: window) { response in
            completion?(response)
        }
    }

    static func confirm(
        message: String,
        informativeText: String? = nil,
        confirmTitle: String,
        cancelTitle: String = I18n.str("Cancel"),
        style: NSAlert.Style = .warning,
        returnConfirms: Bool = true,
        for window: NSWindow?,
        completion: @escaping (Bool) -> Void
    ) {
        let alert = make(
            message: message,
            informativeText: informativeText,
            style: style,
            buttons: [confirmTitle, cancelTitle],
            returnConfirms: returnConfirms
        )
        present(alert, for: window) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }
}

extension NSColor {
    func resolvedColor(for appearance: NSAppearance?) -> NSColor {
        guard let appearance else { return self }

        var resolved = self
        appearance.performAsCurrentDrawingAppearance {
            resolved = self.usingColorSpace(.deviceRGB) ?? self
        }
        return resolved
    }
}

struct ThemeSnapshot {
    let textColor: NSColor
    let secondaryTextColor: NSColor
    let backgroundColor: NSColor
    let selectionBackgroundColor: NSColor
    let titleColor: NSColor
    let linkColor: NSColor
    let listColor: NSColor
    let htmlColor: NSColor
    let underlineColor: NSColor
    let highlightColor: NSColor
    let accentColor: NSColor
    let selectionTextColor: NSColor
    let toastBackgroundColor: NSColor
    let toastTextColor: NSColor
    let dividerColor: NSColor
    let previewDarkBackgroundColor: NSColor

    static func make() async -> ThemeSnapshot {
        await MainActor.run {
            ThemeSnapshot(
                textColor: Theme.textColor,
                secondaryTextColor: Theme.secondaryTextColor,
                backgroundColor: Theme.backgroundColor,
                selectionBackgroundColor: Theme.selectionBackgroundColor,
                titleColor: Theme.titleColor,
                linkColor: Theme.linkColor,
                listColor: Theme.listColor,
                htmlColor: Theme.htmlColor,
                underlineColor: Theme.underlineColor,
                highlightColor: Theme.highlightColor,
                accentColor: Theme.accentColor,
                selectionTextColor: Theme.selectionTextColor,
                toastBackgroundColor: Theme.toastBackgroundColor,
                toastTextColor: Theme.toastTextColor,
                dividerColor: Theme.dividerColor,
                previewDarkBackgroundColor: Theme.previewDarkBackgroundColor
            )
        }
    }
}

extension CTFont {
    /// Whether this face draws every character of `text` itself.
    fileprivate func covers(_ text: String) -> Bool {
        let units = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(self, units, &glyphs, units.count)
    }
}
