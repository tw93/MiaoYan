import Carbon.HIToolbox
import Cocoa
import Foundation
import MiaoYanCore

typealias Font = NSFont
typealias TextView = EditTextView
typealias Color = NSColor

@MainActor
public class TextFormatter {
    private var attributedString: NSMutableAttributedString
    private var attributedSelected: NSAttributedString
    private var type: NoteType
    private var textView: TextView
    private var note: Note
    private var storage: NSTextStorage
    private var selectedRange: NSRange
    private var range: NSRange
    private var cursor: Int?

    private var prevSelectedString: NSAttributedString
    private var prevSelectedRange: NSRange

    private var shouldScanMarkdown: Bool

    init(textView: TextView, note: Note, shouldScanMarkdown: Bool = true) {
        range = textView.selectedRange

        storage = textView.textStorage!
        attributedSelected = textView.attributedString()
        if textView.typingAttributes[.font] == nil {
            textView.typingAttributes[.font] = UserDefaultsManagement.noteFont
        }

        attributedString = NSMutableAttributedString(attributedString: attributedSelected.attributedSubstring(from: range))
        selectedRange = NSRange(0..<attributedString.length)

        type = note.type
        self.textView = textView
        self.note = note

        prevSelectedRange = range
        prevSelectedString = storage.attributedSubstring(from: prevSelectedRange)

        self.shouldScanMarkdown = note.isMarkdown() ? shouldScanMarkdown : false
    }

    /// Bold, italic, underline, strikethrough and inline code, by the rule the
    /// iPhone shares: a second press takes the mark off, the words stay selected.
    func toggle(_ mark: InlineMark) {
        apply(InlineMarks.toggle(mark, in: storage.mutableString, selection: range), rescan: mark == .code)
    }

    /// Turns the selected lines into a heading, list or quote, or back.
    func toggle(_ kind: LineEdits.LineKind) {
        apply(LineEdits.toggle(kind, in: storage.mutableString, selection: range), rescan: true)
    }

    func divider() {
        apply(BlockInsert.divider(in: storage.mutableString, selection: range), rescan: true)
    }

    /// Makes one of MiaoYanCore's edits as a single undo step of its own.
    private func apply(_ edit: LineEdits.Edit?, rescan: Bool) {
        guard let edit else { return }
        if rescan { EditTextView.shouldForceRescan = true }
        textView.breakUndoCoalescing()
        insertText(edit.replacement, replacementRange: edit.range, selectRange: edit.selection)
        textView.breakUndoCoalescing()
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    public func tab() {
        guard let pRange = getParagraphRange() else { return }
        var padding = "  "

        let nsContent = storage.mutableString as NSString
        let beforeLineRange = getLineRangeBefore(str: nsContent, lineRange: pRange)
        if beforeLineRange != nil {
            let beforeText = storage.attributedSubstring(from: beforeLineRange!).string
            if beforeText.isNumberList() { padding = Self.numberedContentPadding(of: beforeText) }
        }
        guard range.length > 0 else {
            let original = storage.attributedSubstring(from: pRange).string
            var text = original
            if text.isNumberList() {
                text = ViewController.replace(validateString: text, regex: "^[0-9-]+[.]", content: "1.")
            }
            // Renumbering "10." to "1." shortens the line: past the number the caret
            // moves by the change in length, not the whole indent, or it left the line.
            let shrink = (original as NSString).length - (text as NSString).length
            let offset = textView.selectedRange().location - pRange.location
            textView.insertText(padding + text, replacementRange: pRange)
            setSelectedRange(NSRange(location: pRange.location + padding.count + max(min(offset, 2), offset - shrink), length: 0))
            return
        }

        let string = storage.attributedSubstring(from: pRange).string
        var lines = [String]()
        var num = 0
        string.enumerateLines { line, _ in
            var newLine = line
            if newLine.isNumberList() {
                num += 1
                newLine = ViewController.replace(validateString: newLine, regex: "^[0-9-]+[.]", content: "\(num).")
            }
            lines.append(padding + newLine)
        }

        let lineBreak = ListContinuation.lineBreak(in: nsContent)
        var result = lines.joined(separator: lineBreak)
        if pRange.upperBound != storage.length { result += lineBreak }

        if textView.textStorage?.length == 0 { EditTextView.shouldForceRescan = true }

        textView.insertText(result, replacementRange: pRange)
        setSelectedRange(NSRange(location: pRange.lowerBound, length: (result as NSString).length))
    }

    /// Spaces that nest a line under the numbered item `line`: its content
    /// column, the marker's width plus the one to four spaces after it
    /// (three for `1. `, four for `10. `), as MiaoYanCore's `LineEdits.indent` does.
    static func numberedContentPadding(of line: String) -> String {
        let ns = line as NSString
        guard let match = numberedMarker.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
            return "   "
        }
        let marker = ns.substring(with: match.range(at: 1)).count
        let gap = ns.substring(with: match.range(at: 2)).count
        let rest = ns.substring(from: NSMaxRange(match.range))
        let width = marker + (gap >= 1 && gap <= 4 && !rest.trimmingCharacters(in: .newlines).isEmpty ? gap : 1)
        return String(repeating: " ", count: width)
    }

    private static let numberedMarker = try! NSRegularExpression(pattern: "^[ \\t]*(\\d{1,9}[.)])( +)")

    func unTab() {
        guard let pRange = getParagraphRange() else { return }
        // Undo what Tab would add here: the content column under a numbered
        // item above (four spaces under `10.`), otherwise up to three.
        var limit = 3
        if let before = getLineRangeBefore(str: storage.mutableString as NSString, lineRange: pRange) {
            let beforeText = storage.attributedSubstring(from: before).string
            if beforeText.isNumberList() { limit = max(limit, Self.numberedContentPadding(of: beforeText).count) }
        }
        guard range.length > 0 else {
            let text = storage.attributedSubstring(from: pRange).string
            let (newText, diff) = removeLeadingIndent(from: text, upTo: limit)
            guard let processedText = newText else { return }

            let replacement: String
            if processedText.isEmpty {
                replacement = pRange.upperBound < storage.length ? "\n" : ""
            } else {
                replacement = processedText
            }
            textView.insertText(replacement, replacementRange: pRange)
            setSelectedRange(NSRange(location: max(pRange.location, range.location - diff), length: 0))
            return
        }

        let string = storage.attributedSubstring(from: pRange).string
        var resultList: [String] = []
        string.enumerateLines { line, _ in
            var processedLine = line
            if !processedLine.isEmpty {
                let (newLine, _) = self.removeLeadingIndent(from: processedLine, upTo: limit)
                if let text = newLine {
                    processedLine = text
                }
            }
            resultList.append(processedLine)
        }

        let lineBreak = ListContinuation.lineBreak(in: storage.mutableString)
        var result = resultList.joined(separator: lineBreak)
        if pRange.upperBound != storage.length { result += lineBreak }
        textView.insertText(result, replacementRange: pRange)
        let finalRange = NSRange(location: pRange.lowerBound, length: (result as NSString).length)
        setSelectedRange(finalRange)
    }

    /// Up to `limit` leading spaces, or one tab.
    private func removeLeadingIndent(from text: String, upTo limit: Int) -> (String?, Int) {
        if text.starts(with: "\t") { return (String(text.dropFirst()), 1) }
        let spaces = min(limit, text.prefix(while: { $0 == " " }).count)
        guard spaces > 0 else { return (nil, 0) }
        return (String(text.dropFirst(spaces)), spaces)
    }

    public func link() {
        let text = "[" + attributedString.string + "]()"
        replaceWith(string: text, range: range)
        if range.length == 0 {
            setSelectedRange(NSRange(location: range.location + 1, length: 0))
        } else {
            setSelectedRange(NSRange(location: range.upperBound + 3, length: 0))
        }
    }

    /// Ticks or clears a task, and makes any other line one, list items and
    /// several lines included.
    public func toggleTodo() {
        guard var edit = LineEdits.todo(in: storage.mutableString, selection: range) else { return }
        // A box that only changes its mark leaves the selection where it was.
        if (edit.replacement as NSString).length == edit.range.length {
            edit = LineEdits.Edit(range: edit.range, replacement: edit.replacement, selection: range)
        }
        apply(edit, rescan: false)
    }

    /// Markers only the Mac continues, on top of `ListContinuation`'s: the
    /// en dash, em dash and bullet a writer types by hand, and `| ` table rows.
    private static let macOnlyMarkerRegex = try? NSRegularExpression(pattern: "^[ \\t]*[\u{2013}\u{2014}\u{2022}|] ")

    /// Return at the end of a line starting with a Mac-only marker: the
    /// marker again, or on a line holding only the marker, the line emptied,
    /// with the same line ending and fenced-code rule as `ListContinuation`.
    /// The caret goes to the end of the replacement.
    static func macOnlyMarkerEdit(in text: NSString, caret: Int) -> (range: NSRange, replacement: String)? {
        guard caret >= 0, caret <= text.length, let regex = macOnlyMarkerRegex else { return nil }
        var start = 0
        var contentsEnd = 0
        text.getParagraphStart(&start, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: caret, length: 0))
        let line = NSRange(location: start, length: contentsEnd - start)
        // The fence check last: it reads the note from the top.
        guard caret == contentsEnd, caret > start, let match = regex.firstMatch(in: text as String, range: line),
            !ListContinuation.isInFencedCode(at: caret, in: text)
        else { return nil }
        if match.range.length == line.length { return (line, "") }
        return (NSRange(location: caret, length: 0), ListContinuation.lineBreak(in: text) + text.substring(with: match.range))
    }

    /// Runs a table key or command when the selection is in a table and
    /// says whether it did: Tab, Shift-Tab and Return there move between
    /// cells and rows instead of indenting or breaking the row.
    @discardableResult
    public func tableEdit(_ command: TableEditing.Command) -> Bool {
        guard let edit = TableEditing.edit(command, in: storage.mutableString, selection: textView.selectedRange, codeLines: storage.codeLines) else { return false }
        if edit.range.length > 0 || !edit.replacement.isEmpty {
            insertText(edit.replacement, replacementRange: edit.range)
        }
        setSelectedRange(edit.selection)
        textView.scrollRangeToVisible(edit.selection)
        return true
    }

    public func newLine() {
        guard let currentParagraphRange = getParagraphRange() else { return }
        let currentParagraph = storage.attributedSubstring(from: currentParagraphRange)
        let selectedRange = textView.selectedRange

        // Return with the caret in a list or quote line runs the
        // rule the iPhone and iPad editor run (MiaoYanCore), so both write
        // the same marker, end a list the same way and skip fenced code.
        if selectedRange.length == 0 {
            let text = storage.string as NSString
            if let edit = ListContinuation.edit(in: text, caret: selectedRange.location) {
                // Counting the numbered items below on replaces the text down
                // to the last number moved. A fenced block in between is
                // drawn as code again only by a pass over the whole note:
                // the pass over an edited range looks for a fence in its
                // first paragraph alone.
                if edit.range.length > 0, ["```", "~~~"].contains(where: { text.range(of: $0, options: .literal, range: edit.range).location != NSNotFound }) {
                    EditTextView.shouldForceRescan = true
                }
                insertText(edit.replacement, replacementRange: edit.range, selectRange: NSRange(location: edit.caret, length: 0))
                return
            }
            if let edit = Self.macOnlyMarkerEdit(in: text, caret: selectedRange.location) {
                let caret = edit.range.location + (edit.replacement as NSString).length
                insertText(edit.replacement, replacementRange: edit.range, selectRange: NSRange(location: caret, length: 0))
                return
            }
        }

        var newLine = "\n"

        if currentParagraph.string.starts(with: "\t"),
            let prefix = currentParagraph.string.getPrefixMatchSequentially(char: "\t")
        {
            if selectedRange.location != currentParagraphRange.location { newLine += prefix }
            let string = TextFormatter.getAttributedCode(string: newLine)
            insertText(string)
            return
        }

        if currentParagraph.string.starts(with: "  "),
            let prefix = currentParagraph.string.getPrefixMatchSequentially(char: " ")
        {
            if selectedRange.location != currentParagraphRange.location { newLine += prefix }
            let string = TextFormatter.getAttributedCode(string: newLine)
            insertText(string)
            return
        }

        textView.insertNewline(nil)
    }

    /// A fenced block around the selected lines, or an empty one on lines of
    /// its own: written at the caret, the fence cut the line in two and was
    /// no fence.
    public func codeBlock() {
        apply(BlockInsert.codeBlock(in: storage.mutableString, selection: range), rescan: true)
    }

    private func replaceWith(string: String, range: NSRange? = nil) {
        var r = textView.selectedRange
        if let range { r = range }
        textView.insertText(string, replacementRange: r)
    }

    // ----------------------------
    // MARK: deinit
    // ----------------------------

    func getParagraphRange() -> NSRange? {
        if range.upperBound <= storage.length {
            let paragraph = storage.mutableString.paragraphRange(for: range)
            return paragraph
        }
        return nil
    }

    private func getParagraphRange(for location: Int) -> NSRange? {
        guard location <= storage.length else { return nil }
        let range = NSRange(location: location, length: 0)
        let paragraphRange = storage.mutableString.paragraphRange(for: range)
        return paragraphRange
    }

    public func setSelectedRange(_ range: NSRange) {
        if range.upperBound <= storage.length { textView.setSelectedRange(range) }
    }

    func getAttributedString() -> NSAttributedString { textView.attributedString() }

    private func insertText(_ string: Any, replacementRange: NSRange? = nil, selectRange: NSRange? = nil) {
        let range = replacementRange ?? textView.selectedRange
        textView.insertText(string, replacementRange: range)
        if let select = selectRange { setSelectedRange(select) }
    }

    public static func getAttributedCode(string: String) -> NSMutableAttributedString {
        let attributedString = NSMutableAttributedString(string: string)
        let range = NSRange(0..<attributedString.length)
        if let fontValue = NotesTextProcessor.codeFont {
            attributedString.addAttribute(.font, value: fontValue as Any, range: range)
        }
        return attributedString
    }

    public func getLineRangeBefore(str: NSString, lineRange: NSRange) -> NSRange? {
        var lineStart = 0
        str.getLineStart(&lineStart, end: nil, contentsEnd: nil, for: lineRange)
        if lineStart == 0 { return nil }
        return str.lineRange(for: NSRange(location: lineStart - 1, length: 0))
    }
}
