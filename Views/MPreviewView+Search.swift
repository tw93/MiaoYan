import Cocoa
import MiaoYanCore
import WebKit

extension MPreviewView {
    private static var searchBarKey: UInt8 = 0
    private static var lastSearchTextKey: UInt8 = 0
    private static var searchTimerKey: UInt8 = 0
    private static var searchSequenceKey: UInt8 = 0
    private static var searchBarHeightConstraintKey: UInt8 = 0

    private var searchBar: PreviewSearchBar? {
        get {
            objc_getAssociatedObject(self, &MPreviewView.searchBarKey) as? PreviewSearchBar
        }
        set {
            objc_setAssociatedObject(self, &MPreviewView.searchBarKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    private var lastSearchText: String {
        get {
            objc_getAssociatedObject(self, &MPreviewView.lastSearchTextKey) as? String ?? ""
        }
        set {
            objc_setAssociatedObject(self, &MPreviewView.lastSearchTextKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    private var searchTimer: Timer? {
        get {
            objc_getAssociatedObject(self, &MPreviewView.searchTimerKey) as? Timer
        }
        set {
            objc_setAssociatedObject(self, &MPreviewView.searchTimerKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    private var searchSequence: Int {
        get {
            objc_getAssociatedObject(self, &MPreviewView.searchSequenceKey) as? Int ?? 0
        }
        set {
            objc_setAssociatedObject(self, &MPreviewView.searchSequenceKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    private var searchBarHeightConstraint: NSLayoutConstraint? {
        get {
            objc_getAssociatedObject(self, &MPreviewView.searchBarHeightConstraintKey) as? NSLayoutConstraint
        }
        set {
            objc_setAssociatedObject(self, &MPreviewView.searchBarHeightConstraintKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    var isSearchBarVisible: Bool {
        searchBar != nil
    }

    private func getViewController() -> ViewController? {
        return self.window?.contentViewController as? ViewController
    }

    func showSearchBar(mode: PreviewSearchBar.Mode = .find) {
        if let existingBar = searchBar {
            existingBar.setMode(mode)

            let newHeight: CGFloat = (mode == .replace) ? 76 : 40
            searchBarHeightConstraint?.constant = newHeight

            existingBar.focusSearchField(selectAll: true)
            if !lastSearchText.isEmpty {
                performSearch(lastSearchText)
            }

            if let vc = getViewController(), existingBar.superview !== vc.view {
                existingBar.removeFromSuperview()
            } else if existingBar.superview != nil {
                return
            }
        }

        let bar = searchBar ?? PreviewSearchBar(frame: .zero)
        if searchBar == nil {
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.configureAppearance(baseColor: determineBackgroundColor())

            bar.onSearch = { [weak self] text in
                self?.scheduleSearch(text)
            }

            bar.onNext = { [weak self] in
                self?.findNext()
            }

            bar.onPrevious = { [weak self] in
                self?.findPrevious()
            }

            bar.onReplace = { [weak self] replaceText in
                self?.replaceNext(with: replaceText)
            }

            bar.onReplaceAll = { [weak self] replaceText in
                self?.replaceAll(with: replaceText)
            }

            bar.onClose = { [weak self] in
                self?.hideSearchBar()
            }
            searchBar = bar
        }

        bar.setMode(mode)

        var targetContainer: NSView?
        var layoutGuideView: NSView?

        if let vc = getViewController() {
            targetContainer = vc.view
            layoutGuideView = self.enclosingScrollView ?? self
        } else if let scrollView = self.enclosingScrollView, let parent = scrollView.superview {
            targetContainer = parent
            layoutGuideView = scrollView
        } else {
            targetContainer = self
            layoutGuideView = self
        }

        if let container = targetContainer, let guide = layoutGuideView {
            if bar.superview !== container {
                container.addSubview(bar)
                activateSearchBarConstraints(bar: bar, container: container, guide: guide, mode: mode)
            }
        }

        DispatchQueue.main.async {
            bar.focusSearchField(selectAll: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if !self.lastSearchText.isEmpty {
                    self.performSearch(self.lastSearchText)
                }
            }
        }
    }

    private func activateSearchBarConstraints(bar: NSView, container: NSView, guide: NSView, mode: PreviewSearchBar.Mode = .find) {
        let barHeight: CGFloat = (mode == .replace) ? 76 : 40
        let barWidth: CGFloat = 360
        let marginRight: CGFloat = 26
        let marginTop: CGFloat = 0

        let heightConstraint = bar.heightAnchor.constraint(equalToConstant: barHeight)
        searchBarHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: guide.topAnchor, constant: marginTop),
            bar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -marginRight),
            bar.widthAnchor.constraint(equalToConstant: barWidth),
            heightConstraint,
        ])
    }

    func hideSearchBar() {
        searchTimer?.invalidate()
        searchTimer = nil
        clearSearchHighlights()
        searchBar?.removeFromSuperview()
        searchBar = nil
        lastSearchText = ""
    }

    private func scheduleSearch(_ text: String) {
        // Cancel previous timer
        searchTimer?.invalidate()

        // If text is empty, clear immediately
        guard !text.isEmpty else {
            performSearch(text)
            return
        }

        // Schedule search with delay (0.15s for quick response)
        searchTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performSearch(text)
            }
        }
    }

    private func performSearch(_ text: String) {
        searchSequence += 1
        guard !text.isEmpty else {
            clearSearchHighlights()
            searchBar?.updateMatchInfo(current: 0, total: 0)
            lastSearchText = ""
            return
        }
        lastSearchText = text
        runFind(.stay)
    }

    enum FindMove: String {
        case stay = "0"
        case next = "1"
        case previous = "-1"
        /// After the page changed: the same match, without scrolling to it.
        case refresh = "null"
    }

    /// Searches again at every step, so the counter and the highlights are
    /// those of the page as it is now, and shows what the page answered.
    private func runFind(_ move: FindMove) {
        let sequence = searchSequence
        evaluateJavaScript(Self.findScript(for: lastSearchText, move: move)) { [weak self] result, _ in
            guard let self, self.searchSequence == sequence, let found = result as? [Int], found.count == 2 else { return }
            self.searchBar?.updateMatchInfo(current: found[0], total: found[1])
        }
    }

    func refreshSearch() {
        guard isSearchBarVisible, !lastSearchText.isEmpty else { return }
        runFind(.refresh)
    }

    func findNext() {
        guard !lastSearchText.isEmpty else { return }
        runFind(.next)
    }

    func findPrevious() {
        guard !lastSearchText.isEmpty else { return }
        runFind(.previous)
    }

    func replaceNext(with replaceText: String) {
        guard let editArea = getViewController()?.editArea else { return }
        editArea.replaceNext(with: replaceText)
    }

    func replaceAll(with replaceText: String) {
        guard let editArea = getViewController()?.editArea else { return }
        editArea.replaceAll(with: replaceText)
    }

    private func focusFirstPreviewMatch(with text: String) {
        guard !text.isEmpty else { return }
        evaluateJavaScript(Self.firstMatchScript(for: text), completionHandler: nil)
    }

    /// Selects and centres the first match of `text` in the page; answers
    /// whether there was one.
    static func firstMatchScript(for text: String) -> String {
        let queryLiteral = HtmlManager.jsStringLiteral(text)
        return """
            (function() {
                const query = \(queryLiteral);
                if (!query) { return false; }
                // Matched case-insensitively on the text itself: lowercasing
                // can change a string's length (`İ`), and an index into the
                // lowered copy then selected the wrong letters.
                const pattern = new RegExp(query.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&'), 'iu');
                const root = document.getElementById('write') || document.body || document.documentElement;
                if (!root) { return false; }
                const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
                if (!walker) { return false; }
                const selection = window.getSelection();
                if (!selection) { return false; }
                while (walker.nextNode()) {
                    const node = walker.currentNode;
                    if (!node || !node.textContent) { continue; }
                    const parent = node.parentElement;
                    if (parent && parent.closest && parent.closest('script, style, nav.toc-nav, .footnote-popover')) {
                        continue;
                    }
                    const textContent = node.textContent;
                    const match = pattern.exec(textContent);
                    if (match) {
                        const range = document.createRange();
                        range.setStart(node, match.index);
                        range.setEnd(node, match.index + match[0].length);
                        selection.removeAllRanges();
                        selection.addRange(range);
                        if (parent && parent.scrollIntoView) {
                            parent.scrollIntoView({ block: 'center', behavior: 'auto' });
                        }
                        return true;
                    }
                }
                return false;
            })();
            """
    }

    /// Finds `text` in what the note's body shows, ignoring case and accents
    /// as the editor's find does, and answers `[current, total]`, counted
    /// from one. The hidden table of contents and the copy of a formula kept
    /// for screen readers are left out. All matches are highlighted and the
    /// current one more strongly (`::highlight` in base.css), which touches no
    /// element; before Safari 17.2 the current one is selected instead.
    static func findScript(for text: String, move: FindMove) -> String {
        #"""
        (function() {
            const move = \#(move.rawValue);
            const fold = (s) => s.replace(/[\u00C0-\u024F\u1E00-\u1EFF]/g, (c) => c.normalize('NFD')[0]);
            const query = fold(\#(HtmlManager.jsStringLiteral(text)));
            const root = document.getElementById('write') || document.body;
            if (!query || !root) { return [0, 0]; }

            // One string of the shown text, a break character between blocks,
            // so a match can cross `<b>` and a highlighted token but not a paragraph.
            const styles = new Map();
            // Closed `<details>` text: older WebKit still gives it a box, so ask
            // the element instead of the layout.
            const folded = (el) => {
                for (let d = el.closest('details:not([open])'); d; d = d.parentElement.closest('details:not([open])')) {
                    const summary = d.querySelector(':scope > summary');
                    if (!summary || !summary.contains(el)) { return true; }
                }
                return false;
            };
            const styleOf = (el) => {
                let known = styles.get(el);
                if (!known) {
                    const style = getComputedStyle(el);
                    const inline = /^(inline|contents|ruby)/.test(style.display) && el !== root;
                    known = {
                        block: inline ? styleOf(el.parentElement).block : el,
                        shown: style.visibility === 'visible' && (style.display === 'contents' || el.getClientRects().length > 0) && !folded(el)
                    };
                    styles.set(el, known);
                }
                return known;
            };
            const skipped = 'script, style, nav.toc-nav, .footnote-popover, .katex-mathml';
            const nodes = [], starts = [];
            let all = '', block = null;
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (node.nodeType !== Node.TEXT_NODE) {
                    if (node.nodeName === 'BR') { all += '\0'; }
                    continue;
                }
                const parent = node.parentElement;
                const style = styleOf(parent);
                if (!style.shown || (parent.closest(skipped) && !parent.closest('.markmap-foreign'))) { continue; }
                if (style.block !== block) { all += '\0'; block = style.block; }
                nodes.push(node);
                starts.push(all.length);
                all += node.data;
            }

            const pattern = query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+');
            const ranges = [];
            let at = 0;
            for (const match of fold(all).matchAll(new RegExp(pattern, 'giu'))) {
                const end = match.index + match[0].length;
                while (at + 1 < nodes.length && starts[at + 1] <= match.index) { at += 1; }
                let last = at;
                while (last + 1 < nodes.length && starts[last + 1] < end) { last += 1; }
                const range = document.createRange();
                range.setStart(nodes[at], match.index - starts[at]);
                range.setEnd(nodes[last], end - starts[last]);
                if (range.getClientRects().length) { ranges.push(range); }
            }

            const highlights = window.CSS && CSS.highlights && window.Highlight ? CSS.highlights : null;
            if (highlights) {
                highlights.delete('miaoyan-find');
                highlights.delete('miaoyan-find-current');
            }
            const total = ranges.length;
            const before = window.__miaoyanFind;
            let index = before && before.query === query ? before.index + (move || 0) : 0;
            index = move ? (index + total) % (total || 1) : Math.max(0, Math.min(index, total - 1));
            window.__miaoyanFind = { query, index };
            if (move !== null || !total) { window.getSelection().removeAllRanges(); }
            if (!total) { return [0, 0]; }

            const current = ranges[index];
            if (highlights) {
                highlights.set('miaoyan-find', new Highlight(...ranges.filter((range) => range !== current)));
                highlights.set('miaoyan-find-current', new Highlight(current));
            } else {
                window.getSelection().addRange(current);
            }
            if (move === null) { return [index + 1, total]; }

            // Sideways first, for a match far along a wide table or code line.
            for (let el = current.startContainer.parentElement; el && el !== root; el = el.parentElement) {
                if (el.scrollWidth <= el.clientWidth || !/auto|scroll/.test(getComputedStyle(el).overflowX)) { continue; }
                const box = el.getBoundingClientRect(), rect = current.getBoundingClientRect();
                if (rect.left < box.left || rect.right > box.right) { el.scrollLeft += rect.left - box.left - box.width / 3; }
            }
            const rect = current.getBoundingClientRect();
            if (rect.top < 60 || rect.bottom > window.innerHeight - 20) {
                window.scrollBy(0, (rect.top + rect.bottom - window.innerHeight) / 2);
            }
            return [index + 1, total];
        })();
        """#
    }

    static let clearFindHighlightsScript = """
        if (window.CSS && CSS.highlights) { CSS.highlights.delete('miaoyan-find'); CSS.highlights.delete('miaoyan-find-current'); }
        delete window.__miaoyanFind;
        """

    func clearSearchHighlights() {
        evaluateJavaScript("window.getSelection().removeAllRanges(); \(Self.clearFindHighlightsScript) true;", completionHandler: nil)
    }

    /// Scrolls the standalone preview to the first match of the active sidebar /
    /// list search when opening a note from search results.
    func scrollToActiveListSearchIfNeeded(for note: Note?, query: String? = nil) {
        guard !isSearchBarVisible,
            let note,
            let rawQuery = query ?? activeListSearchText(),
            !rawQuery.isEmpty
        else { return }
        let markdown = note.content.string
        if let term = NoteMetadataIndex.firstPresentHighlightTerm(for: rawQuery, in: markdown) {
            focusFirstPreviewMatch(with: term)
        } else if let bodyLine = NoteMetadataIndex.firstMatchBodyLine(for: rawQuery, in: markdown) {
            let script = """
                (function() {
                    const targetLine = \(bodyLine);
                    const el = document.querySelector('[data-sourcepos^="' + targetLine + ':"]');
                    if (el && el.scrollIntoView) {
                        el.scrollIntoView({ block: 'center', behavior: 'auto' });
                        return true;
                    }
                    return false;
                })();
                """
            evaluateJavaScript(script, completionHandler: nil)
        }
    }

    func activeListSearchText() -> String? {
        if let vc = window?.contentViewController as? ViewController {
            let trimmed = vc.search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }
}
