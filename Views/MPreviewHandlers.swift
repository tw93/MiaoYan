import Cocoa
import MiaoYanCore
import WebKit

/// The TOC badge reached the screen, so it is not offered again.
class HandlerTOCTip: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        UserDefaultsManagement.hasShownTOCTip = true
    }
}
/// The floating panel's button that docks the table of contents beside the text.
class HandlerDockOutline: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        (message.webView?.window?.contentViewController as? ViewController)?.outline.dock()
    }
}
/// A remote image the page measured once it loaded (`data-measure`), kept so
/// the next render reserves its box (`RemoteImageSizes`).
class HandlerImageSize: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any], let url = body["src"] as? String,
            let width = (body["width"] as? NSNumber)?.intValue, let height = (body["height"] as? NSNumber)?.intValue
        else { return }
        RemoteImageSizes.shared.record(url: url, width: width, height: height)
    }
}
/// A remote image the page has no size for yet asks for one here; the size
/// read from the file's header goes back to the page, which gives the image's
/// box its ratio while the file is still downloading (`RemoteImageProbe`).
class HandlerImageProbe: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let src = message.body as? String, !src.isEmpty, src.count < 4096 else { return }
        Task { @MainActor [weak webView = message.webView] in
            guard let size = await RemoteImageProbe.shared.size(of: src), let webView else { return }
            let script = "window.MiaoYanCommon && MiaoYanCommon.applyImageSize(\(HtmlManager.jsStringLiteral(src)), \(size.width), \(size.height));"
            webView.evaluateJavaScript(script, completionHandler: nil)
        }
    }
}
class HandlerCheckbox: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let position = message.body as? String else { return }
        // Toggle the note the preview shows, which can trail the list
        // selection while a render is still landing.
        let preview = message.webView as? MPreviewView
        guard let note = preview?.displayedNote ?? EditTextView.note else { return }
        let editor = preview?.window.flatMap(HandlerCheckbox.editor(in:))
        // `line:12:x`: the item's line in the body and what its box held.
        let parts = position.split(separator: ":")
        // Until the new page is on screen, the click came from the old one.
        guard parts.count == 3, parts[0] == "line", let bodyLine = Int(parts[1]), preview?.isShowingEarlierPage != true,
            HandlerCheckbox.toggle(bodyLine: bodyLine, wasTicked: parts[2] == "x", shownIn: preview?.renderedText, note: note, editor: editor)
        else {
            // The page drew the tick before asking; the note did not take it.
            preview?.evaluateJavaScript("MiaoYanCommon.undoLastTick(); true", completionHandler: nil)
            // Not once another note was opened: its page is on the way.
            if let preview, EditTextView.note === note, preview.renderedText != nil, preview.renderedText != note.content.string {
                preview.updateContent(note: note)
            }
            return
        }
    }

    /// Ticks or clears the task at `bodyLine`; false when the note keeps its
    /// text. A note in the Trash is not edited, as in the editor
    /// (`toggleTaskCheckboxIfClicked`), nor is one whose text could not be
    /// read, nor one with letters still being composed.
    static func toggle(bodyLine: Int, wasTicked: Bool, shownIn rendered: String?, note: Note, editor: EditTextView?) -> Bool {
        let holder = editor?.storageNote === note ? editor : nil
        guard !note.isTrash(), holder?.isActivelyComposingIME != true else { return false }
        let text: String
        // Beside the preview the editor's text is the newest. Under a page
        // that covers it the note's is: a sync or an earlier tick may have
        // changed the note alone.
        if let holder, !holder.isCoveredByPage, EditTextView.note === note {
            text = holder.string
        } else {
            note.ensureContentLoaded()
            text = note.content.unLoadImages().string
        }
        guard !note.loadFailed, let range = taskMarkerRange(in: text, bodyLine: bodyLine) else { return false }
        let marker = (text as NSString).substring(with: range)
        guard (marker != " ") == wasTicked, rendered.map({ isSameTask(at: bodyLine, in: text, as: $0) }) ?? true else { return false }
        // The same text in both: ticked in the editor, Command-Z can take it back.
        if let holder, EditTextView.note === note, holder.string == text {
            return holder.toggleTask(at: range)
        }
        let updated = NSMutableAttributedString(string: text)
        updated.replaceCharacters(in: range, with: toggled(marker))
        note.save(content: updated)
        // Left as it was, the covered editor's text went back over the tick
        // once the page was gone.
        holder?.syncPreviewOwnedBuffer(for: note, previewOnly: false)
        return true
    }

    /// Whether the task at `bodyLine` is the one the page shows there: a line
    /// added above it since the page was drawn puts its neighbour on that
    /// line. Ticks are left out, as the page draws its own.
    nonisolated static func isSameTask(at bodyLine: Int, in text: String, as rendered: String) -> Bool {
        func upToTask(_ text: String) -> String? {
            guard let range = taskMarkerRange(in: text, bodyLine: bodyLine) else { return nil }
            let text = text as NSString
            return text.substring(to: NSMaxRange(text.lineRange(for: range)))
                .replacingOccurrences(of: #"\[[xX]\]"#, with: "[ ]", options: .regularExpression)
                .trimmingCharacters(in: .newlines)
        }
        return upToTask(text) == upToTask(rendered)
    }

    nonisolated static func toggled(_ marker: String) -> String {
        marker == " " ? "x" : " "
    }

    /// The range of the space or x inside `[ ]` on the task item at
    /// `bodyLine`; the iPhone reader ticks through the same `TaskMarker`.
    nonisolated static func taskMarkerRange(in text: String, bodyLine: Int) -> NSRange? {
        TaskMarker.range(in: text, bodyLine: bodyLine)
    }

    private static func editor(in window: NSWindow) -> EditTextView? {
        var stack: [NSView] = window.contentView.map { [$0] } ?? []
        while let view = stack.popLast() {
            if let editor = view as? EditTextView { return editor }
            stack.append(contentsOf: view.subviews)
        }
        return nil
    }
}

// Used to solve the adaptation of the left border/title color change with background color in PPT mode.

class HandlerRevealBackgroundColor: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? String, let vc = AppContext.shared.viewController else { return }
        let message = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if message == "" {
            vc.titleLabel.backgroundColor = Theme.backgroundColor
        } else {
            vc.sidebarSplitView.setValue(NSColor(css: message), forKey: "dividerColor")
            vc.splitView.setValue(NSColor(css: message), forKey: "dividerColor")
        }
    }
}

class HandlerPreviewScroll: NSObject, WKScriptMessageHandler {
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let previewView = message.webView as? MPreviewView else {
            return
        }

        guard let dict = message.body as? [String: Any],
            let lineNum = (dict["line"] as? NSNumber)?.doubleValue
        else { return }
        Task { @MainActor in
            previewView.recordPreviewScroll(line: CGFloat(lineNum))
            (previewView.window?.contentViewController as? ViewController)?.outline.previewDidMove()
        }
    }
}
