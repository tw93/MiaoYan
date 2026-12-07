import AppKit
import MiaoYanCore

// MARK: - Shortcut Template Structure
struct ShortcutTemplate {
    let content: String
    let cursorOffset: Int
    let cursorLength: Int

    init(content: String, cursorOffset: Int, cursorLength: Int = 0) {
        self.content = content
        self.cursorOffset = cursorOffset
        self.cursorLength = cursorLength
    }

    init(template: String) {
        let parsed = SlashShortcut.parseTemplate(template)
        self.content = parsed.content
        self.cursorOffset = parsed.cursorOffset
        self.cursorLength = parsed.cursorLength
    }

    init(_ expansion: SlashExpansion) {
        self.content = expansion.content
        self.cursorOffset = expansion.cursorOffset
        self.cursorLength = expansion.cursorLength
    }
}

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

    func getTemplate(for key: String) -> ShortcutTemplate? {
        guard let command = SlashCommand(rawValue: key.lowercased()) else { return nil }
        return ShortcutTemplate(SlashShortcut.expansion(for: command, strings: localizedStrings()))
    }
}

extension EditTextView {
    // MARK: - Shortcut Expansion
    func handleShortcutExpansion() -> Bool {
        guard let storage = textStorage else { return false }

        let range = selectedRange()
        let text = storage.string as NSString

        // Get the current line
        let lineRange = text.lineRange(for: range)
        let beforeCursor = text.substring(with: NSRange(location: lineRange.location, length: range.location - lineRange.location))

        // Extract shortcut if present
        guard let shortcut = extractShortcut(from: beforeCursor) else { return false }

        return expandShortcut(shortcut, at: range)
    }

    private func extractShortcut(from text: String) -> String? {
        // Simple suffix matching - more efficient than regex for this case
        guard text.hasSuffix("/") == false else { return nil }

        let components = text.components(separatedBy: "/")
        guard let lastComponent = components.last,
            !lastComponent.isEmpty,
            lastComponent.allSatisfy({ $0.isLetter || $0.isNumber })
        else {
            return nil
        }

        return lastComponent
    }

    private func expandShortcut(_ shortcut: String, at range: NSRange) -> Bool {
        guard let template = ShortcutTemplateManager.shared.getTemplate(for: shortcut),
            let textStorage = textStorage
        else {
            return false
        }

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

        let replaceRange = NSRange(location: replaceStart, length: replaceLength)

        // Perform text replacement
        replaceText(template.content, in: replaceRange)

        // Set cursor position based on template with bounds checking
        let newCursorPosition = replaceRange.location + template.cursorOffset
        let finalLength = textStorage.length
        let safeCursorPosition = min(newCursorPosition, finalLength)
        let safeCursorLength = min(template.cursorLength, max(0, finalLength - safeCursorPosition))

        let newRange = NSRange(location: safeCursorPosition, length: safeCursorLength)
        setSelectedRange(newRange)

        // Links in the lines the template now covers; the rest of the note did not change.
        let inserted = NSRange(location: replaceRange.location, length: min(template.content.utf16.count, finalLength - replaceRange.location))
        fillHighlightLinks(range: textStorage.mutableString.paragraphRange(for: inserted))

        return true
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
