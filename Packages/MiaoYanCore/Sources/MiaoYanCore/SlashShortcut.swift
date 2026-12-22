import Foundation

/// Quick-insert slash commands shared by the Mac (`/<name>` + Tab) and the
/// iPhone and iPad editor (suggestion strip over the keyboard, plus Tab on a
/// hardware keyboard).
public enum SlashCommand: String, CaseIterable, Equatable, Hashable, Sendable {
    case table
    case task
    case time
    case fold
    case mermaid
    case markmap
    case plantuml
    case img
    case video

    /// The command with its leading slash, as typed in a note.
    public var trigger: String { "/" + rawValue }

    /// Whether this command inserts a block-level Markdown construct that needs
    /// its own line (and a blank line when placed right above text).
    public var isBlock: Bool {
        switch self {
        case .table, .markmap, .mermaid, .plantuml, .fold, .task:
            return true
        case .img, .video, .time:
            return false
        }
    }
}

/// Localized placeholder words filled into expanded slash templates.
public struct SlashTemplateStrings: Equatable, Sendable {
    public var tableHeaders: [String]
    public var topic: String
    public var branch1: String
    public var item1: String
    public var item2: String
    public var branch2: String
    public var item3: String
    public var start: String
    public var process: String
    public var finish: String
    public var message: String
    public var clickToExpand: String
    public var contentGoesHere: String
    public var task1: String
    public var task2: String
    public var finishedTask: String

    public init(
        tableHeaders: [String] = ["Column 1", "Column 2", "Column 3"],
        topic: String = "Topic",
        branch1: String = "Branch 1",
        item1: String = "Item 1",
        item2: String = "Item 2",
        branch2: String = "Branch 2",
        item3: String = "Item 3",
        start: String = "Start",
        process: String = "Process",
        finish: String = "Finish",
        message: String = "Message",
        clickToExpand: String = "Click to expand",
        contentGoesHere: String = "Content goes here",
        task1: String = "Task 1",
        task2: String = "Task 2",
        finishedTask: String = "Finished task"
    ) {
        self.tableHeaders = tableHeaders
        self.topic = topic
        self.branch1 = branch1
        self.item1 = item1
        self.item2 = item2
        self.branch2 = branch2
        self.item3 = item3
        self.start = start
        self.process = process
        self.finish = finish
        self.message = message
        self.clickToExpand = clickToExpand
        self.contentGoesHere = contentGoesHere
        self.task1 = task1
        self.task2 = task2
        self.finishedTask = finishedTask
    }
}

/// An open `/...` query sitting immediately before the caret.
public struct SlashQuery: Equatable, Sendable {
    /// UTF-16 offset of the leading `/`.
    public let slashLocation: Int
    /// Range covering `/` and every query character up to the caret.
    public let replaceRange: NSRange
    /// Letters and digits typed after `/` (empty right after typing `/`).
    public let query: String

    public init(slashLocation: Int, replaceRange: NSRange, query: String) {
        self.slashLocation = slashLocation
        self.replaceRange = replaceRange
        self.query = query
    }
}

/// Expanded template text with the UTF-16 selection relative to `content`.
public struct SlashExpansion: Equatable, Sendable {
    public let content: String
    public let cursorOffset: Int
    public let cursorLength: Int

    public init(content: String, cursorOffset: Int, cursorLength: Int = 0) {
        self.content = content
        self.cursorOffset = cursorOffset
        self.cursorLength = cursorLength
    }
}

/// A single text replacement applying a slash command to a note.
public struct SlashEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    public let selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }
}

/// Shared slash-command detection, candidate ranking, and template expansion.
public enum SlashShortcut {
    private static let maxQueryLength = 16

    /// Returns the active `/...` query at `caret`, or `nil` when `caret` is not
    /// immediately after a standalone `/` command token or sits inside code.
    public static func activeQuery(in text: NSString, caret: Int) -> SlashQuery? {
        guard caret >= 1, caret <= text.length else { return nil }
        let lineRange = SourceLines.range(around: caret, in: text)
        guard caret > lineRange.location else { return nil }

        let scanFloor = max(lineRange.location, caret - maxQueryLength - 1)
        var cursor = caret - 1
        var slashLocation: Int?

        while cursor >= scanFloor {
            let unit = text.character(at: cursor)
            if unit == 0x2F {  // '/'
                slashLocation = cursor
                break
            }
            guard isQueryUnit(unit) else { return nil }
            if cursor == scanFloor { break }
            cursor -= 1
        }

        guard let slash = slashLocation else { return nil }
        // Require line start or whitespace before `/` so URLs (`https://`),
        // dates (`2026/12`), and paths (`a/b`, `/i/pic.png`) never trigger.
        if slash > lineRange.location {
            let prev = text.character(at: slash - 1)
            guard prev == 0x20 || prev == 0x09 || prev == 0x3000 else { return nil }
        }

        let lineLead = text.substring(with: lineRange).drop { $0 == " " || $0 == "\t" }
        guard !lineLead.hasPrefix("```"), !lineLead.hasPrefix("~~~"),
            !isInsideInlineCode(in: text, lineRange: lineRange, offset: slash),
            !TableEditing.codeLineStarts(in: text, covering: lineRange).contains(lineRange.location)
        else { return nil }

        let queryRange = NSRange(location: slash + 1, length: caret - (slash + 1))
        let query = text.substring(with: queryRange)
        return SlashQuery(
            slashLocation: slash,
            replaceRange: NSRange(location: slash, length: caret - slash),
            query: query
        )
    }

    /// Ranks slash commands matching `query` (exact, then prefix, then substring).
    public static func candidates(matching query: String) -> [SlashCommand] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return Array(SlashCommand.allCases) }

        var exact: [SlashCommand] = []
        var prefix: [SlashCommand] = []
        var contains: [SlashCommand] = []

        for command in SlashCommand.allCases {
            let name = command.rawValue
            if name == needle {
                exact.append(command)
            } else if name.hasPrefix(needle) {
                prefix.append(command)
            } else if name.contains(needle) {
                contains.append(command)
            }
        }
        return exact + prefix + contains
    }

    /// Expands `command` using localized `strings`.
    public static func expansion(
        for command: SlashCommand,
        strings: SlashTemplateStrings = SlashTemplateStrings(),
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> SlashExpansion {
        switch command {
        case .table:
            let headers = strings.tableHeaders.isEmpty ? ["Column 1", "Column 2", "Column 3"] : strings.tableHeaders
            let table = TableEditing.template(headers: headers)
            return SlashExpansion(
                content: table.text,
                cursorOffset: table.selection.location,
                cursorLength: table.selection.length
            )
        case .img:
            return parseTemplate("<img src=\"{{cursor}}\" width=\"800\">")
        case .video:
            return parseTemplate(
                "<video width=\"800px\" preload=\"metadata\" loop autoplay controls muted><source src=\"{{cursor}}\" type=\"video/mp4\"></video>"
            )
        case .markmap:
            return parseTemplate(
                """
                ```markmap
                # {{select}}\(strings.topic){{/select}}
                ## \(strings.branch1)
                - \(strings.item1)
                - \(strings.item2)
                ## \(strings.branch2)
                - \(strings.item3)
                ```
                """
            )
        case .mermaid:
            return parseTemplate(
                """
                ```mermaid
                graph LR
                A[{{select}}\(strings.start){{/select}}] --> B[\(strings.process)]
                B --> C[\(strings.finish)]
                ```
                """
            )
        case .plantuml:
            return parseTemplate(
                """
                ```plantuml
                @startuml
                participant A
                participant B
                A -> B: {{select}}\(strings.message){{/select}}
                @enduml
                ```
                """
            )
        case .fold:
            return parseTemplate(
                """
                <details>
                <summary>{{select}}\(strings.clickToExpand){{/select}}</summary>

                \(strings.contentGoesHere)

                </details>
                """
            )
        case .task:
            return parseTemplate(
                """
                - [ ] {{select}}\(strings.task1){{/select}}
                - [ ] \(strings.task2)
                - [x] \(strings.finishedTask)
                """
            )
        case .time:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let timeString = formatter.string(from: now)
            return SlashExpansion(content: timeString, cursorOffset: timeString.utf16.count, cursorLength: 0)
        }
    }

    /// Builds the replacement edit for expanding `command` over `query`.
    /// When `text` is supplied, block-level commands isolate themselves with
    /// newlines so mid-line expansion or text on the following line never
    /// produces invalid Markdown or merges into a table.
    public static func completionEdit(
        for command: SlashCommand,
        query: SlashQuery,
        in text: NSString? = nil,
        strings: SlashTemplateStrings = SlashTemplateStrings(),
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> SlashEdit {
        var expanded = expansion(for: command, strings: strings, now: now, timeZone: timeZone)
        let lineBreak = text.map(ListContinuation.lineBreak) ?? "\n"
        if lineBreak != "\n" {
            // A note written with CRLF keeps one kind of line ending; the
            // words to select hold none, so only their place moves.
            let lead = (expanded.content as NSString).substring(to: expanded.cursorOffset).replacingOccurrences(of: "\n", with: lineBreak)
            expanded = SlashExpansion(
                content: expanded.content.replacingOccurrences(of: "\n", with: lineBreak),
                cursorOffset: (lead as NSString).length, cursorLength: expanded.cursorLength)
        }
        var replaceRange = query.replaceRange
        var prefix = ""
        var suffix = ""

        if let text, command.isBlock, replaceRange.location <= text.length, NSMaxRange(replaceRange) <= text.length {
            let lineRange = text.lineRange(for: NSRange(location: replaceRange.location, length: 0))
            let beforeSlash = text.substring(
                with: NSRange(location: lineRange.location, length: replaceRange.location - lineRange.location)
            )
            if let marker = LineMarker(beforeSlash) {
                return markerEdit(for: command, expanded: expanded, after: marker, replacing: replaceRange, in: text)
            }
            if beforeSlash.contains(where: { !$0.isWhitespace }) {
                // Trim horizontal spaces right before `/` so the preceding line stays clean.
                var trimStart = replaceRange.location
                while trimStart > lineRange.location {
                    let ch = text.character(at: trimStart - 1)
                    if ch == 0x20 || ch == 0x09 || ch == 0x3000 {
                        trimStart -= 1
                    } else {
                        break
                    }
                }
                replaceRange = NSRange(location: trimStart, length: NSMaxRange(replaceRange) - trimStart)
                prefix = lineBreak + lineBreak
            }

            let afterEnd = NSMaxRange(replaceRange)
            if afterEnd < text.length {
                let nextChar = text.character(at: afterEnd)
                if nextChar != 0x0A && nextChar != 0x0D {
                    suffix = lineBreak + lineBreak
                } else {
                    let afterLineBreak = afterEnd + (nextChar == 0x0D && afterEnd + 1 < text.length && text.character(at: afterEnd + 1) == 0x0A ? 2 : 1)
                    if afterLineBreak < text.length {
                        let followingChar = text.character(at: afterLineBreak)
                        if followingChar != 0x0A && followingChar != 0x0D {
                            suffix = lineBreak
                        }
                    }
                }
            }
        }

        let content = prefix + expanded.content + suffix
        let expandedLength = (expanded.content as NSString).length
        let prefixLength = (prefix as NSString).length
        let offset = min(max(expanded.cursorOffset, 0), expandedLength)
        let selectionLength = min(max(expanded.cursorLength, 0), expandedLength - offset)
        return SlashEdit(
            range: replaceRange,
            replacement: content,
            selection: NSRange(location: replaceRange.location + prefixLength + offset, length: selectionLength)
        )
    }

    /// What stands before the `/` when it is only quote, list and task marks:
    /// `> `, `- `, `  1. `, `> - [ ] `.
    private struct LineMarker {
        /// The quote marks, ending in a space; empty outside a quote.
        let quote: String
        let indent: String

        private static let regex = try? NSRegularExpression(
            pattern: #"^((?: {0,3}>[ \t]?)*)([ \t]*)((?:(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?)*)$"#)

        init?(_ words: String) {
            let text = words as NSString
            guard let match = Self.regex?.firstMatch(in: words, range: NSRange(location: 0, length: text.length)),
                match.range(at: 1).length + match.range(at: 3).length > 0
            else { return nil }
            let quote = text.substring(with: match.range(at: 1))
            self.quote = quote.hasSuffix(">") ? quote + " " : quote
            indent = text.substring(with: match.range(at: 2))
        }

        /// The quote marks alone, for an empty line that keeps the quote whole.
        var emptyLine: String {
            var line = quote
            while line.last?.isWhitespace == true { line.removeLast() }
            return line
        }
    }

    /// A block typed right after a marker takes the list or task mark's
    /// place, and in a quote every line of it carries the quote. Set apart
    /// from the marker instead, a lone `-` was left under the line above,
    /// which Markdown reads as a heading's underline.
    private static func markerEdit(
        for command: SlashCommand, expanded: SlashExpansion, after marker: LineMarker, replacing query: NSRange, in text: NSString
    ) -> SlashEdit {
        let line = text.lineRange(for: NSRange(location: query.location, length: 0))
        let lineBreak = ListContinuation.lineBreak(in: text)
        // Tasks stay where the item stood in its list; any other block starts the line.
        let lead = marker.quote + (command == .task ? marker.indent : "")
        func carried(_ part: String) -> String {
            lead + part.components(separatedBy: lineBreak).joined(separator: lineBreak + lead)
        }

        /// Whether the line at `location` has words that would join the block.
        func joins(_ location: Int) -> Bool {
            var words = text.substring(with: text.lineRange(for: NSRange(location: location, length: 0)))
            if !marker.quote.isEmpty {
                guard let mark = words.range(of: #"^(?: {0,3}>[ \t]?)+"#, options: .regularExpression) else { return false }
                words.removeSubrange(mark)
            }
            if command == .task, words.range(of: #"^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]"#, options: .regularExpression) != nil { return false }
            return words.contains { !$0.isWhitespace }
        }

        let above = command != .task && line.location > 0 && joins(line.location - 1) ? marker.emptyLine + lineBreak : ""

        var range = NSRange(location: line.location, length: NSMaxRange(query) - line.location)
        var contentsEnd = 0
        text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: line.location, length: 0))
        let rest = text.substring(with: NSRange(location: NSMaxRange(range), length: max(0, contentsEnd - NSMaxRange(range))))
        var below = ""
        if rest.contains(where: { !$0.isWhitespace }) {
            below = lineBreak + marker.emptyLine + lineBreak + marker.quote
        } else {
            range.length = contentsEnd - range.location
            if NSMaxRange(line) < text.length, joins(NSMaxRange(line)) { below = lineBreak + marker.emptyLine }
        }

        let content = expanded.content as NSString
        let selectionStart = above + carried(content.substring(to: expanded.cursorOffset))
        return SlashEdit(
            range: range,
            replacement: above + carried(expanded.content) + below,
            selection: NSRange(location: range.location + (selectionStart as NSString).length, length: expanded.cursorLength)
        )
    }

    /// Parses `{{cursor}}` or `{{select}}...{{/select}}` placeholders into a
    /// `SlashExpansion`.
    public static func parseTemplate(_ template: String) -> SlashExpansion {
        let cursorMarker = "{{cursor}}"
        let selectionStartMarker = "{{select}}"
        let selectionEndMarker = "{{/select}}"

        let mutable = NSMutableString(string: template)
        let nsTemplate = template as NSString

        let selectionStartRange = nsTemplate.range(of: selectionStartMarker)
        let selectionEndRange = nsTemplate.range(of: selectionEndMarker)
        let cursorMarkerRange = nsTemplate.range(of: cursorMarker)

        var cursorOffset = 0
        var cursorLength = 0

        if selectionStartRange.location != NSNotFound,
            selectionEndRange.location != NSNotFound,
            selectionEndRange.location >= selectionStartRange.location
        {
            let selectionContentStart = selectionStartRange.location + selectionStartRange.length
            cursorOffset = selectionStartRange.location
            cursorLength = max(0, selectionEndRange.location - selectionContentStart)

            mutable.deleteCharacters(in: selectionEndRange)
            mutable.deleteCharacters(in: selectionStartRange)
        } else if cursorMarkerRange.location != NSNotFound {
            cursorOffset = cursorMarkerRange.location
            mutable.deleteCharacters(in: cursorMarkerRange)
        } else {
            cursorOffset = mutable.length
            cursorLength = 0
        }

        var result = mutable as String
        if result.hasPrefix("\n") {
            result.removeFirst()
            cursorOffset = max(0, cursorOffset - 1)
        }

        let finalLength = (result as NSString).length
        cursorOffset = min(cursorOffset, finalLength)
        if cursorLength > 0 {
            cursorLength = min(cursorLength, max(0, finalLength - cursorOffset))
        }
        return SlashExpansion(content: result, cursorOffset: cursorOffset, cursorLength: cursorLength)
    }

    private static func isQueryUnit(_ unit: unichar) -> Bool {
        (unit >= 0x30 && unit <= 0x39)  // 0-9
            || (unit >= 0x41 && unit <= 0x5A)  // A-Z
            || (unit >= 0x61 && unit <= 0x7A)  // a-z
    }

    private static func isInsideInlineCode(in text: NSString, lineRange: NSRange, offset: Int) -> Bool {
        var openCount = 0
        var i = lineRange.location
        while i < offset {
            if text.character(at: i) == 0x60 {  // '`'
                var run = 1
                while i + run < offset, text.character(at: i + run) == 0x60 {
                    run += 1
                }
                if openCount == 0 {
                    openCount = run
                } else if run == openCount {
                    openCount = 0
                }
                i += run
            } else {
                i += 1
            }
        }
        return openCount > 0
    }
}
