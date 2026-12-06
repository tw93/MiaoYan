import Foundation

/// Lightweight zero-JS syntax highlighter for Finder Quick Look code blocks.
/// Uses MiaoYan's `--hljs-*` light/dark palette without shipping a JS runtime.
enum QuickLookSyntaxHighlighter {
    private static let cStyleKeywords: Set<String> = [
        "actor", "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
        "default", "defer", "do", "else", "enum", "export", "extends", "extension", "extern",
        "false", "fileprivate", "final", "finally", "fn", "for", "from", "func", "function",
        "go", "guard", "if", "impl", "import", "in", "init", "inout", "interface", "internal",
        "is", "let", "loop", "match", "mod", "mut", "new", "nil", "null", "of", "open",
        "override", "package", "private", "protocol", "pub", "public", "range", "repeat",
        "return", "select", "self", "Self", "static", "struct", "super", "switch", "this",
        "throw", "throws", "trait", "true", "try", "type", "typealias", "typeof", "undefined",
        "unsafe", "use", "var", "void", "where", "while", "yield",
    ]

    private static let pythonKeywords: Set<String> = [
        "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del",
        "elif", "else", "except", "False", "finally", "for", "from", "global", "if", "import",
        "in", "is", "lambda", "None", "nonlocal", "not", "or", "pass", "raise", "return",
        "True", "try", "while", "with", "yield",
    ]

    private static let shellKeywords: Set<String> = [
        "case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function",
        "if", "in", "local", "return", "set", "then", "until", "while",
    ]

    private static let sqlKeywords: Set<String> = [
        "ALTER", "AND", "AS", "ASC", "BETWEEN", "BY", "CREATE", "DELETE", "DESC", "DISTINCT",
        "DROP", "FROM", "GROUP", "HAVING", "IN", "INDEX", "INNER", "INSERT", "INTO", "IS",
        "JOIN", "LEFT", "LIMIT", "NOT", "NULL", "OFFSET", "ON", "OR", "ORDER", "OUTER",
        "PRIMARY", "RIGHT", "SELECT", "SET", "TABLE", "UNION", "UPDATE", "VALUES", "WHERE",
    ]

    static func highlightCodeBlocks(in html: String) -> String {
        let pattern = #"<pre><code(?: class="language-([A-Za-z0-9_+.#-]+)")?>([\s\S]*?)</code></pre>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return html }
        var output = html
        let matches = regex.matches(in: html, options: [], range: NSRange(html.startIndex..., in: html))
        for match in matches.reversed() {
            guard
                let fullRange = Range(match.range, in: output),
                let codeRange = Range(match.range(at: 2), in: output)
            else { continue }

            let language: String
            if match.range(at: 1).location != NSNotFound, let langRange = Range(match.range(at: 1), in: output) {
                language = String(output[langRange]).lowercased()
            } else {
                language = ""
            }

            let escapedCode = String(output[codeRange])
            let rawCode = unescapeHTML(escapedCode)
            let highlighted = language.isEmpty ? escapedCode : highlight(code: rawCode, language: language)
            let langAttr = language.isEmpty ? "" : " data-lang=\"\(QuickLookMarkdownRenderer.escapeHTML(language))\""
            let classAttr = language.isEmpty ? "" : " class=\"language-\(QuickLookMarkdownRenderer.escapeHTML(language))\""
            let replacement = "<pre\(langAttr)><code\(classAttr)>\(highlighted)</code></pre>"
            output.replaceSubrange(fullRange, with: replacement)
        }
        return output
    }

    static func highlight(code: String, language: String) -> String {
        let lang = language.lowercased()
        if lang == "json" || lang == "jsonc" {
            return highlightJSON(code)
        }
        if lang == "yaml" || lang == "yml" {
            return highlightYAML(code)
        }
        if lang == "html" || lang == "xml" || lang == "svg" {
            return highlightMarkup(code)
        }
        if lang == "css" || lang == "scss" {
            return highlightCSS(code)
        }

        let isHashComment = ["py", "python", "sh", "bash", "zsh", "shell", "rb", "ruby", "toml"].contains(lang)
        let isSQL = lang == "sql"
        let keywords: Set<String>
        switch lang {
        case "py", "python":
            keywords = pythonKeywords
        case "sh", "bash", "zsh", "shell":
            keywords = shellKeywords
        case "sql":
            keywords = sqlKeywords
        default:
            keywords = cStyleKeywords
        }
        return tokenizeCode(code, keywords: keywords, hashComments: isHashComment, sqlMode: isSQL)
    }

    private static func tokenizeCode(
        _ code: String,
        keywords: Set<String>,
        hashComments: Bool,
        sqlMode: Bool
    ) -> String {
        let chars = Array(code)
        let count = chars.count
        var index = 0
        var out = ""
        out.reserveCapacity(code.count * 2)

        while index < count {
            let ch = chars[index]

            // Line comments: //, #, or -- (SQL)
            if (!hashComments && !sqlMode && ch == "/" && index + 1 < count && chars[index + 1] == "/")
                || (hashComments && ch == "#")
                || (sqlMode && ch == "-" && index + 1 < count && chars[index + 1] == "-")
            {
                let start = index
                while index < count && chars[index] != "\n" { index += 1 }
                out += span("hl-c", String(chars[start..<index]))
                continue
            }

            // Block comments: /* ... */
            if ch == "/" && index + 1 < count && chars[index + 1] == "*" {
                let start = index
                index += 2
                while index + 1 < count && !(chars[index] == "*" && chars[index + 1] == "/") {
                    index += 1
                }
                index = min(count, index + 2)
                out += span("hl-c", String(chars[start..<index]))
                continue
            }

            // Strings: "...", '...', `...`
            if ch == "\"" || ch == "'" || ch == "`" {
                let quote = ch
                let start = index
                index += 1
                while index < count {
                    if chars[index] == "\\" && index + 1 < count {
                        index += 2
                        continue
                    }
                    if chars[index] == quote {
                        index += 1
                        break
                    }
                    if chars[index] == "\n" && quote != "`" {
                        break
                    }
                    index += 1
                }
                out += span("hl-s", String(chars[start..<index]))
                continue
            }

            // Attributes / decorators / preprocessor directives
            if ch == "@" && index + 1 < count && isIdentStart(chars[index + 1]) {
                let start = index
                index += 1
                while index < count && isIdentContinue(chars[index]) { index += 1 }
                out += span("hl-a", String(chars[start..<index]))
                continue
            }

            // Numbers
            if ch.isASCII && ch.isNumber {
                let start = index
                while index < count && isNumberPart(chars[index]) { index += 1 }
                out += span("hl-n", String(chars[start..<index]))
                continue
            }

            // Identifiers, keywords, types
            if isIdentStart(ch) {
                let start = index
                while index < count && isIdentContinue(chars[index]) { index += 1 }
                let word = String(chars[start..<index])
                let lookup = sqlMode ? word.uppercased() : word
                if keywords.contains(lookup) {
                    out += span("hl-k", word)
                } else if !sqlMode && word.first?.isUppercase == true && word.count > 1 {
                    out += span("hl-t", word)
                } else {
                    out += QuickLookMarkdownRenderer.escapeHTML(word)
                }
                continue
            }

            out += QuickLookMarkdownRenderer.escapeHTML(String(ch))
            index += 1
        }
        return out
    }

    private static func highlightJSON(_ code: String) -> String {
        let pattern = #"("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"#
        return applyRegexHighlight(code, pattern: pattern) { match, source in
            if match.range(at: 1).location != NSNotFound, let textRange = Range(match.range(at: 1), in: source) {
                let token = String(source[textRange])
                if match.range(at: 2).location != NSNotFound, let colonRange = Range(match.range(at: 2), in: source) {
                    return span("hl-a", token) + QuickLookMarkdownRenderer.escapeHTML(String(source[colonRange]))
                }
                return span("hl-s", token)
            }
            if match.range(at: 3).location != NSNotFound, let r = Range(match.range(at: 3), in: source) {
                return span("hl-k", String(source[r]))
            }
            if match.range(at: 4).location != NSNotFound, let r = Range(match.range(at: 4), in: source) {
                return span("hl-n", String(source[r]))
            }
            return nil
        }
    }

    private static func highlightYAML(_ code: String) -> String {
        let lines = code.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return lines.map { lineSub -> String in
            let line = String(lineSub)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                return span("hl-c", line)
            }
            if let colonIndex = line.firstIndex(of: ":") {
                let keyPart = String(line[..<colonIndex])
                let rest = String(line[colonIndex...])
                if !keyPart.trimmingCharacters(in: .whitespaces).isEmpty && !keyPart.contains("\"") {
                    return span("hl-a", keyPart) + QuickLookMarkdownRenderer.escapeHTML(rest)
                }
            }
            return QuickLookMarkdownRenderer.escapeHTML(line)
        }.joined(separator: "\n")
    }

    private static func highlightMarkup(_ code: String) -> String {
        let pattern = #"<!--[\s\S]*?-->|</?[A-Za-z][A-Za-z0-9:-]*|\b[A-Za-z_:][A-Za-z0-9:._-]*(?==)|"(?:\\.|[^"\\])*""#
        return applyRegexHighlight(code, pattern: pattern) { match, source in
            guard let range = Range(match.range, in: source) else { return nil }
            let token = String(source[range])
            if token.hasPrefix("<!--") { return span("hl-c", token) }
            if token.hasPrefix("<") { return span("hl-k", token) }
            if token.hasPrefix("\"") { return span("hl-s", token) }
            return span("hl-a", token)
        }
    }

    private static func highlightCSS(_ code: String) -> String {
        let pattern = #"/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|#[0-9a-fA-F]{3,8}\b|--[A-Za-z0-9-]+|\b\d+(?:\.\d+)?(?:px|em|rem|%|vh|vw|s|ms)?\b"#
        return applyRegexHighlight(code, pattern: pattern) { match, source in
            guard let range = Range(match.range, in: source) else { return nil }
            let token = String(source[range])
            if token.hasPrefix("/*") { return span("hl-c", token) }
            if token.hasPrefix("\"") || token.hasPrefix("'") { return span("hl-s", token) }
            if token.hasPrefix("--") { return span("hl-a", token) }
            return span("hl-n", token)
        }
    }

    private static func applyRegexHighlight(
        _ source: String,
        pattern: String,
        transform: (NSTextCheckingResult, String) -> String?
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return QuickLookMarkdownRenderer.escapeHTML(source)
        }
        let matches = regex.matches(in: source, options: [], range: NSRange(source.startIndex..., in: source))
        var cursor = source.startIndex
        var out = ""
        for match in matches {
            guard let range = Range(match.range, in: source) else { continue }
            if range.lowerBound > cursor {
                out += QuickLookMarkdownRenderer.escapeHTML(String(source[cursor..<range.lowerBound]))
            }
            if let replacement = transform(match, source) {
                out += replacement
            } else {
                out += QuickLookMarkdownRenderer.escapeHTML(String(source[range]))
            }
            cursor = range.upperBound
        }
        if cursor < source.endIndex {
            out += QuickLookMarkdownRenderer.escapeHTML(String(source[cursor...]))
        }
        return out
    }

    private static func span(_ cls: String, _ text: String) -> String {
        "<span class=\"\(cls)\">\(QuickLookMarkdownRenderer.escapeHTML(text))</span>"
    }

    private static func isIdentStart(_ ch: Character) -> Bool {
        ch == "_" || (ch.isASCII && ch.isLetter)
    }

    private static func isIdentContinue(_ ch: Character) -> Bool {
        ch == "_" || (ch.isASCII && (ch.isLetter || ch.isNumber))
    }

    private static func isNumberPart(_ ch: Character) -> Bool {
        ch == "." || ch == "_" || ch == "x" || ch == "X"
            || (ch.isASCII && (ch.isNumber || ("a"..."f").contains(ch) || ("A"..."F").contains(ch)))
    }

    private static func unescapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
