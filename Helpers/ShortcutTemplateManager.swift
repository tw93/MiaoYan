import AppKit
import MiaoYanCore

// MARK: - Shortcut Template Manager
@MainActor
class ShortcutTemplateManager {
    static let shared = ShortcutTemplateManager()

    private init() {}

    /// The placeholder words come in the interface's language (they were
    /// Chinese for every reader until 2026-11-21); the Chinese ones are the
    /// words the templates always had.
    private func localizedStrings() -> SlashTemplateStrings {
        func word(_ key: String) -> String { I18n.str(key) }
        return SlashTemplateStrings(
            tableHeaders: [word("Column 1"), word("Column 2"), word("Column 3")],
            topic: word("Topic"),
            branch1: word("Branch 1"),
            item1: word("Item 1"),
            item2: word("Item 2"),
            branch2: word("Branch 2"),
            item3: word("Item 3"),
            start: word("Start"),
            process: word("Process"),
            finish: word("Finish"),
            message: word("Message"),
            clickToExpand: word("Click to expand"),
            contentGoesHere: word("Content goes here"),
            task1: word("Task 1"),
            task2: word("Task 2"),
            finishedTask: word("Finished task")
        )
    }

    /// The template for `key` in place of `range`, a block one set apart from
    /// the words around it as the iPhone writes it: a line of text right under
    /// `/table` became one of its rows.
    func edit(for key: String, replacing range: NSRange, in text: NSString) -> SlashEdit? {
        guard let command = SlashCommand(rawValue: key.lowercased()) else { return nil }
        let query = SlashQuery(slashLocation: range.location, replaceRange: range, query: key)
        return SlashShortcut.completionEdit(for: command, query: query, in: text, strings: localizedStrings())
    }
}

extension EditTextView {
    // MARK: - Shortcut Expansion
    func handleShortcutExpansion() -> Bool {
        guard let storage = textStorage else { return false }

        let range = selectedRange()
        guard range.length == 0 else { return false }
        let text = storage.string as NSString

        // Do not expand inside fenced code blocks.
        if Self.isInsideFencedCodeBlock(text: text, offset: range.location) {
            return false
        }

        // Get the current line
        let lineRange = text.lineRange(for: range)
        let beforeCursor = text.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))

        // Do not expand inside inline code spans.
        if Self.isInsideInlineCode(beforeCursor) {
            return false
        }

        // Extract shortcut if present
        guard let shortcut = extractShortcut(from: beforeCursor) else { return false }

        return expandShortcut(shortcut, at: range)
    }

    private static func isInsideFencedCodeBlock(text: NSString, offset: Int) -> Bool {
        var inFence = false
        var fenceChar: unichar = 0
        var fenceCount = 0
        var pos = 0
        let limit = min(offset, text.length)
        while pos < limit {
            let lineRange = text.lineRange(for: NSRange(location: pos, length: 0))
            if lineRange.location >= limit { break }
            let end = min(NSMaxRange(lineRange), limit)
            var scan = lineRange.location
            var spaces = 0
            while scan < end, spaces < 3, text.character(at: scan) == 0x20 {
                scan += 1
                spaces += 1
            }
            if scan < end {
                let ch = text.character(at: scan)
                if ch == 0x60 || ch == 0x7E {
                    var count = 0
                    while scan + count < end, text.character(at: scan + count) == ch {
                        count += 1
                    }
                    if count >= 3 {
                        if !inFence {
                            inFence = true
                            fenceChar = ch
                            fenceCount = count
                        } else if ch == fenceChar, count >= fenceCount {
                            inFence = false
                        }
                    }
                }
            }
            pos = NSMaxRange(lineRange)
            if pos <= lineRange.location { break }
        }
        return inFence
    }

    private static func isInsideInlineCode(_ beforeCursor: String) -> Bool {
        var count = 0
        var escaped = false
        for ch in beforeCursor {
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
            } else if ch == "`" {
                count += 1
            }
        }
        return count % 2 == 1
    }

    private func extractShortcut(from text: String) -> String? {
        // Simple suffix matching - more efficient than regex for this case
        guard text.hasSuffix("/") == false else { return nil }

        // Skip URLs like https://example.com/time
        let currentToken = text.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        if currentToken.contains("://") {
            return nil
        }

        let components = text.components(separatedBy: "/")
        guard let lastComponent = components.last,
            !lastComponent.isEmpty,
            lastComponent.allSatisfy({ $0.isLetter || $0.isNumber })
        else {
            return nil
        }

        // `src/img` and `../img` are paths. Words written without spaces run
        // straight into the slash, so only a Latin character before it counts.
        if components.count > 1, let before = components[components.count - 2].last, before.isASCII, !before.isWhitespace {
            return nil
        }

        return lastComponent
    }

    private func expandShortcut(_ shortcut: String, at range: NSRange) -> Bool {
        guard let textStorage = textStorage else { return false }

        // The range to replace is the shortcut plus its "/" when one is typed.
        // A bare word at the start of a line ("img" then Tab) has no slash,
        // and counting one anyway swallowed the line break before it, pulling
        // the template and the caret up onto the previous line.
        let shortcutLength = (shortcut as NSString).length
        let shortcutStart = range.location - shortcutLength
        guard shortcutStart >= 0 else { return false }
        let hasSlash = shortcutStart > 0 && (textStorage.string as NSString).character(at: shortcutStart - 1) == 0x2F
        let replaceStart = hasSlash ? shortcutStart - 1 : shortcutStart
        let replaceLength = range.location - replaceStart

        // Bounds checking
        guard replaceStart >= 0,
            replaceStart + replaceLength <= textStorage.length
        else {
            return false
        }

        guard
            let edit = ShortcutTemplateManager.shared.edit(
                for: shortcut, replacing: NSRange(location: replaceStart, length: replaceLength), in: textStorage.string as NSString)
        else { return false }

        apply(edit)
        return true
    }

    /// Format > Quick Input: the template goes in at once, a block one under
    /// the line of the caret or the selection, so no line is cut in two and
    /// no selected words are lost.
    func insertTemplate(_ command: SlashCommand) {
        guard let textStorage, isEditable, !hasMarkedText(), EditTextView.note != nil else { return }
        window?.makeFirstResponder(self)
        var range = selectedRange()
        if command.isBlock {
            var end = 0
            let last = NSRange(location: max(range.location, NSMaxRange(range) - 1), length: 0)
            textStorage.mutableString.getLineStart(nil, end: nil, contentsEnd: &end, for: last)
            range = NSRange(location: end, length: 0)
        }
        guard let edit = ShortcutTemplateManager.shared.edit(for: command.rawValue, replacing: range, in: textStorage.mutableString) else { return }
        breakUndoCoalescing()
        apply(edit)
        breakUndoCoalescing()
        scrollRangeToVisible(selectedRange())
    }

    private func apply(_ edit: SlashEdit) {
        guard let textStorage else { return }

        // Perform text replacement
        replaceText(edit.replacement, in: edit.range)

        // Set cursor position based on template with bounds checking
        let finalLength = textStorage.length
        let safeCursorPosition = min(edit.selection.location, finalLength)
        let safeCursorLength = min(edit.selection.length, max(0, finalLength - safeCursorPosition))

        let newRange = NSRange(location: safeCursorPosition, length: safeCursorLength)
        setSelectedRange(newRange)

        // Links in the lines the template now covers; the rest of the note did not change.
        let inserted = NSRange(location: edit.range.location, length: min(edit.replacement.utf16.count, finalLength - edit.range.location))
        fillHighlightLinks(range: textStorage.mutableString.paragraphRange(for: inserted))
    }

    // MARK: - Text Replacement Helper
    private func replaceText(_ text: String, in range: NSRange) {
        // shouldChangeText registers the undo for this edit; without it the
        // typing undo kept the old range and Command-Z cut into the template.
        guard let textStorage = textStorage, shouldChangeText(in: range, replacementString: text) else { return }

        // Preserve text attributes when replacing
        let attributes = typingAttributes
        let attributedText = NSAttributedString(string: text, attributes: attributes)

        textStorage.replaceCharacters(in: range, with: attributedText)

        // Lays out the inserted text only; the whole container laid out every line below it again.
        layoutManager?.ensureLayout(forCharacterRange: NSRange(location: range.location, length: attributedText.length))
        didChangeText()
    }
}
