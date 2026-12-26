import Cocoa
import Highlightr

@MainActor
enum CodeBlockHighlighter {
    private static var cachedCodeBlockRegex: NSRegularExpression?

    static func getCodeBlockRegex(pattern: String) -> NSRegularExpression? {
        if let cached = cachedCodeBlockRegex {
            return cached
        }

        guard
            let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.allowCommentsAndWhitespace, .anchorsMatchLines]
            )
        else {
            return nil
        }

        cachedCodeBlockRegex = regex
        return regex
    }

    static func highlightCode(
        attributedString: NSMutableAttributedString,
        range: NSRange,
        language: String? = nil,
        body: NSRange? = nil
    ) {
        guard range.upperBound <= attributedString.length else {
            return
        }

        if NotesTextProcessor.shouldSkipCodeHighlighting {
            applyBasicCodeStyle(attributedString: attributedString, range: range)
            return
        }

        let maxCodeBlockSize = NotesTextProcessor.shouldUseSimplifiedHighlighting ? 500 : 6000
        if range.length > maxCodeBlockSize {
            applyBasicCodeStyle(attributedString: attributedString, range: range)
            return
        }

        let bodyRange = body ?? range
        let resolvedLanguage = language ?? NotesTextProcessor.getLanguage(attributedString.mutableString.substring(with: range))
        applyBasicCodeStyle(attributedString: attributedString, range: range, language: resolvedLanguage)
        if let body {
            for fence in [NSRange(range.location..<body.location), NSRange(body.upperBound..<range.upperBound)] {
                attributedString.addAttribute(.foregroundColor, value: NotesTextProcessor.syntaxColor, range: fence)
            }
        }
        // With an unknown or plain language, keep the plain code face.
        // Guessing against all grammars on every key stalls the editor.
        guard bodyRange.length > 0, let resolvedLanguage, let highlighter = NotesTextProcessor.getHighlighter() else { return }
        let bodyString = attributedString.mutableString.substring(with: bodyRange)
        guard let code = highlighter.highlight(bodyString, as: resolvedLanguage),
            code.length == bodyRange.length, code.string == bodyString
        else {
            return
        }

        code.enumerateAttribute(.foregroundColor, in: NSRange(0..<code.length)) { color, local, _ in
            guard let color else { return }
            let target = NSRange(location: bodyRange.location + local.location, length: local.length)
            attributedString.addAttribute(.foregroundColor, value: color, range: target)
        }
    }

    /// Sets every HTML tag in the editor's own text face and size, in the
    /// code colour, leaving text between tags as prose (face picked
    /// 2026-10-19, colour 2026-10-25). Tags in a smaller system face
    /// read as code beside the prose. Never `highlightCode`: that gave an
    /// `<img>` line the code font and the code-block mark, and the mark then
    /// made the next keystroke re-highlight the whole paragraph as code.
    static func highlightInlineHTML(attributedString: NSMutableAttributedString, range: NSRange) {
        guard range.length > 0, range.upperBound <= attributedString.length else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NotesTextProcessor.font,
            .foregroundColor: NotesTextProcessor.codeColor,
        ]
        let source = attributedString.string
        htmlTagRegex.enumerateMatches(in: source, range: range) { match, _, _ in
            guard let tag = match?.range, tag.upperBound <= attributedString.length,
                NotesTextProcessor.getSpanCodeBlockRange(content: attributedString, range: tag) == nil
            else { return }
            attributedString.addAttributes(attributes, range: tag)
            attributedString.fixAttributes(in: tag)
        }
    }

    /// Every tag on its own, opening, closing, self-closing or a comment, so
    /// nested and multi-line HTML (`<video><source></video>`, a `<table>`)
    /// reads the same as a lone `<img>`. An autolink (`<https://…>`) is not a
    /// tag: its name would run into a colon.
    private static let htmlTagRegex = try! NSRegularExpression(
        pattern: "<!--.*?-->|</?[A-Za-z][A-Za-z0-9-]*(?:\\s[^<>]*)?/?>")

    static func highlightFencedAndIndentCodeBlocks(attributedString: NSMutableAttributedString, pattern: String) {
        let range = NSRange(0..<attributedString.length)
        guard range.length > 0 else { return }

        guard let regex = getCodeBlockRegex(pattern: pattern) else {
            return
        }

        regex.enumerateMatches(in: attributedString.string, range: range) { result, _, _ in
            guard let result, result.range.upperBound <= attributedString.length else { return }
            highlightCode(attributedString: attributedString, range: result.range, body: result.range(at: 4))
        }
    }

    private static func applyBasicCodeStyle(
        attributedString: NSMutableAttributedString,
        range: NSRange,
        language: String? = nil
    ) {
        guard range.upperBound <= attributedString.length else {
            return
        }

        if let codeFont = NotesTextProcessor.codeFont {
            attributedString.addAttribute(.font, value: codeFont, range: range)
        }
        attributedString.addAttribute(.foregroundColor, value: NotesTextProcessor.codeBlockPlainColor, range: range)
        attributedString.removeAttribute(.markHighlight, range: range)
        attributedString.removeAttribute(.backgroundColor, range: range)
        attributedString.removeAttribute(.link, range: range)
        attributedString.removeAttribute(NoteAttribute.autoLink, range: range)
        attributedString.addAttribute(.codeBlock, value: true, range: range)
        if let language {
            attributedString.addAttribute(.codeLanguage, value: language, range: range)
        } else {
            attributedString.removeAttribute(.codeLanguage, range: range)
        }
        attributedString.fixAttributes(in: range)
    }
}
