import Foundation

/// Converts structured clipboard fragments without loading the page or its resources.
/// Returning nil leaves the clipboard's plain text in charge, notably for editor syntax spans.
public enum HtmlPasteConverter {

    private static let structureRegex = try? NSRegularExpression(
        pattern: #"<(h[1-6]|table|ul|ol|blockquote|pre|figure)[\s>]|<p\b[^>]*mso-list\s*:|<annotation\b[^>]*encoding\s*=\s*["'][^"']*tex|<\w+\b[^>]*(?:data-(?:latex|math|tex)\s*=|class\s*=\s*["'][^"']*katex-display)"#,
        options: [.caseInsensitive]
    )

    public static func convertIfStructured(_ html: String) -> String? {
        guard containsBlockStructure(html) else { return nil }
        let markdown = convert(html)
        return markdown.isEmpty ? nil : markdown
    }

    public static func containsBlockStructure(_ html: String) -> Bool {
        guard let regex = structureRegex else { return false }
        let range = NSRange(location: 0, length: (html as NSString).length)
        return regex.firstMatch(in: html, options: [], range: range) != nil
    }

    public static func convert(_ html: String) -> String {
        guard let root = HTMLNode.parse(html) else { return "" }
        prepareDOM(root)
        let body = root.firstDescendant(named: "body") ?? root
        let markdown = renderBlockChildren(of: body)
        return markdown.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Lightweight HTML5 Fragment Parser

    private final class HTMLNode {
        enum Kind {
            case root
            case element(String)
            case text(String)
        }

        var kind: Kind
        var attributes: [String: String]
        var children: [HTMLNode] = []

        init(kind: Kind, attributes: [String: String] = [:]) {
            self.kind = kind
            self.attributes = attributes
        }

        var tagName: String? {
            if case .element(let name) = kind { return name }
            return nil
        }

        func attr(_ name: String) -> String? {
            attributes[name.lowercased()]
        }

        func appendChild(_ child: HTMLNode) {
            children.append(child)
        }

        func firstDescendant(named target: String) -> HTMLNode? {
            if tagName == target { return self }
            for child in children {
                if let found = child.firstDescendant(named: target) {
                    return found
                }
            }
            return nil
        }

        var textContent: String {
            switch kind {
            case .text(let s):
                return s
            case .root, .element:
                var out = ""
                for child in children { out += child.textContent }
                return out
            }
        }

        private static let voidTags: Set<String> = [
            "area", "base", "br", "col", "embed", "hr", "img", "input",
            "link", "meta", "param", "source", "track", "wbr",
        ]

        private static let rawTextTags: Set<String> = ["script", "style", "textarea", "title"]

        private static let autoCloseParagraphOn: Set<String> = [
            "address", "article", "aside", "blockquote", "details", "div", "dl",
            "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2",
            "h3", "h4", "h5", "h6", "header", "hr", "main", "nav", "ol", "p",
            "pre", "section", "table", "ul",
        ]

        static func parse(_ html: String) -> HTMLNode? {
            let root = HTMLNode(kind: .root)
            var stack: [HTMLNode] = [root]
            let scalars = Array(html.unicodeScalars)
            let count = scalars.count
            var i = 0

            while i < count {
                if scalars[i] == "<" {
                    if i + 3 < count, scalars[i + 1] == "!", scalars[i + 2] == "-", scalars[i + 3] == "-" {
                        i = consumeComment(scalars, from: i + 4)
                        continue
                    }
                    if i + 1 < count, scalars[i + 1] == "!" || scalars[i + 1] == "?" {
                        i = consumeDeclarationOrCDATA(scalars, from: i, parent: stack.last ?? root)
                        continue
                    }
                    if i + 2 < count, scalars[i + 1] == "/", isASCIIAlpha(scalars[i + 2]) {
                        i = consumeClosingTag(scalars, from: i + 2, stack: &stack)
                        continue
                    }
                    if i + 1 < count, isASCIIAlpha(scalars[i + 1]) {
                        i = consumeOpeningTag(scalars, from: i + 1, stack: &stack, root: root)
                        // Keep recursive rendering bounded even for a malformed fragment.
                        if stack.count > 96 { return nil }
                        continue
                    }
                }

                let textStart = i
                i += 1
                while i < count, scalars[i] != "<" { i += 1 }
                appendText(
                    String(String.UnicodeScalarView(scalars[textStart..<i])),
                    to: stack.last ?? root
                )
            }

            return root
        }

        private static func appendText(_ raw: String, to parent: HTMLNode) {
            guard !raw.isEmpty else { return }
            let decoded = decodeEntities(raw)
            guard !decoded.isEmpty else { return }
            if let last = parent.children.last, case .text(let prev) = last.kind {
                last.kind = .text(prev + decoded)
            } else {
                parent.appendChild(HTMLNode(kind: .text(decoded)))
            }
        }

        private static func popStack(_ stack: inout [HTMLNode], upTo name: String, stopBoundary: Set<String> = []) {
            guard
                let matchIndex = stack.lastIndex(where: { node in
                    guard let tag = node.tagName else { return false }
                    return tag == name || stopBoundary.contains(tag)
                })
            else { return }
            if stack[matchIndex].tagName == name {
                stack.removeSubrange(matchIndex..<stack.count)
            }
        }

        private static func consumeComment(_ scalars: [UnicodeScalar], from start: Int) -> Int {
            var i = start
            let count = scalars.count
            while i + 2 < count {
                if scalars[i] == "-", scalars[i + 1] == "-", scalars[i + 2] == ">" {
                    return i + 3
                }
                i += 1
            }
            return count
        }

        private static func consumeDeclarationOrCDATA(
            _ scalars: [UnicodeScalar], from start: Int, parent: HTMLNode
        ) -> Int {
            let count = scalars.count
            var i = start
            if i + 8 < count,
                String(String.UnicodeScalarView(scalars[i..<(i + 9)])).uppercased() == "<![CDATA["
            {
                i += 9
                let bodyStart = i
                while i + 2 < count, !(scalars[i] == "]" && scalars[i + 1] == "]" && scalars[i + 2] == ">") {
                    i += 1
                }
                let cdata = String(String.UnicodeScalarView(scalars[bodyStart..<i]))
                if !cdata.isEmpty {
                    parent.appendChild(HTMLNode(kind: .text(cdata)))
                }
                return min(count, i + 3)
            }
            while i < count, scalars[i] != ">" { i += 1 }
            return i < count ? i + 1 : count
        }

        private static func consumeClosingTag(
            _ scalars: [UnicodeScalar], from start: Int, stack: inout [HTMLNode]
        ) -> Int {
            let count = scalars.count
            var i = start
            while i < count, scalars[i] != ">", !isHTMLSpace(scalars[i]) { i += 1 }
            let name = String(String.UnicodeScalarView(scalars[start..<i])).lowercased()
            while i < count, scalars[i] != ">" { i += 1 }
            popStack(&stack, upTo: name)
            return i < count ? i + 1 : count
        }

        private static func consumeOpeningTag(
            _ scalars: [UnicodeScalar], from start: Int, stack: inout [HTMLNode], root: HTMLNode
        ) -> Int {
            let count = scalars.count
            var i = start
            while i < count, !isHTMLSpace(scalars[i]), scalars[i] != ">", scalars[i] != "/" { i += 1 }
            let name = String(String.UnicodeScalarView(scalars[start..<i])).lowercased()
            let parsedAttrs = parseTagAttributes(scalars, from: i)
            i = parsedAttrs.nextIndex

            applyImplicitEndTags(forOpening: name, stack: &stack)
            let node = HTMLNode(kind: .element(name), attributes: parsedAttrs.attributes)
            (stack.last ?? root).appendChild(node)

            if rawTextTags.contains(name), !parsedAttrs.selfClosing {
                return consumeRawTextElement(scalars, from: i, name: name, into: node)
            }
            if !parsedAttrs.selfClosing, !voidTags.contains(name) {
                stack.append(node)
            }
            return i
        }

        private struct ParsedTagAttributes {
            let attributes: [String: String]
            let selfClosing: Bool
            let nextIndex: Int
        }

        private static func parseTagAttributes(
            _ scalars: [UnicodeScalar], from start: Int
        ) -> ParsedTagAttributes {
            let count = scalars.count
            var i = start
            var attrs: [String: String] = [:]
            var selfClosing = false

            while i < count {
                while i < count, isHTMLSpace(scalars[i]) { i += 1 }
                if i >= count { break }
                if scalars[i] == ">" {
                    i += 1
                    break
                }
                if scalars[i] == "/" {
                    selfClosing = true
                    i += 1
                    if i < count, scalars[i] == ">" {
                        i += 1
                        break
                    }
                    continue
                }
                let attrStart = i
                while i < count, !isHTMLSpace(scalars[i]), scalars[i] != "=", scalars[i] != ">", scalars[i] != "/" {
                    i += 1
                }
                let attrName = String(String.UnicodeScalarView(scalars[attrStart..<i])).lowercased()
                if attrName.isEmpty {
                    i += 1
                    continue
                }
                while i < count, isHTMLSpace(scalars[i]) { i += 1 }
                var attrValue = ""
                if i < count, scalars[i] == "=" {
                    let valResult = parseAttributeValue(scalars, from: i + 1)
                    attrValue = valResult.value
                    i = valResult.nextIndex
                }
                attrs[attrName] = attrValue
            }
            return ParsedTagAttributes(attributes: attrs, selfClosing: selfClosing, nextIndex: i)
        }

        private static func parseAttributeValue(
            _ scalars: [UnicodeScalar], from start: Int
        ) -> (value: String, nextIndex: Int) {
            let count = scalars.count
            var i = start
            while i < count, isHTMLSpace(scalars[i]) { i += 1 }
            if i < count, scalars[i] == "\"" || scalars[i] == "'" {
                let quote = scalars[i]
                i += 1
                let valStart = i
                while i < count, scalars[i] != quote { i += 1 }
                let decoded = decodeEntities(String(String.UnicodeScalarView(scalars[valStart..<i])))
                return (decoded, i < count ? i + 1 : count)
            }
            let valStart = i
            while i < count, !isHTMLSpace(scalars[i]), scalars[i] != ">" { i += 1 }
            let decoded = decodeEntities(String(String.UnicodeScalarView(scalars[valStart..<i])))
            return (decoded, i)
        }

        private static func applyImplicitEndTags(forOpening name: String, stack: inout [HTMLNode]) {
            if autoCloseParagraphOn.contains(name) {
                popStack(&stack, upTo: "p", stopBoundary: ["td", "th", "li", "blockquote"])
            }
            if name == "li" {
                popStack(&stack, upTo: "li", stopBoundary: ["ul", "ol"])
            } else if name == "td" || name == "th" {
                popStack(&stack, upTo: "td", stopBoundary: ["tr", "table"])
                popStack(&stack, upTo: "th", stopBoundary: ["tr", "table"])
            } else if name == "tr" {
                popStack(&stack, upTo: "td", stopBoundary: ["tr", "table"])
                popStack(&stack, upTo: "th", stopBoundary: ["tr", "table"])
                popStack(&stack, upTo: "tr", stopBoundary: ["thead", "tbody", "tfoot", "table"])
            } else if name == "tbody" || name == "tfoot" {
                popStack(&stack, upTo: "tr", stopBoundary: ["thead", "tbody", "tfoot", "table"])
                popStack(&stack, upTo: "thead", stopBoundary: ["table"])
                popStack(&stack, upTo: "tbody", stopBoundary: ["table"])
            }
        }

        private static func consumeRawTextElement(
            _ scalars: [UnicodeScalar], from start: Int, name: String, into node: HTMLNode
        ) -> Int {
            let count = scalars.count
            var i = start
            let closeNeedle = Array("</\(name)".unicodeScalars)
            while i < count {
                if i + closeNeedle.count < count,
                    matchesCaseInsensitive(scalars, at: i, needle: closeNeedle)
                {
                    let nextChar = scalars[i + closeNeedle.count]
                    if nextChar == ">" || isHTMLSpace(nextChar) {
                        break
                    }
                }
                i += 1
            }
            let raw = String(String.UnicodeScalarView(scalars[start..<i]))
            if !raw.isEmpty {
                node.appendChild(HTMLNode(kind: .text(decodeEntities(raw))))
            }
            while i < count, scalars[i] != ">" { i += 1 }
            return i < count ? i + 1 : count
        }

        private static func isASCIIAlpha(_ s: UnicodeScalar) -> Bool {
            (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122)
        }

        private static func isHTMLSpace(_ s: UnicodeScalar) -> Bool {
            s.value == 0x20 || s.value == 0x09 || s.value == 0x0A || s.value == 0x0D || s.value == 0x0C
        }

        private static func matchesCaseInsensitive(
            _ scalars: [UnicodeScalar], at offset: Int, needle: [UnicodeScalar]
        ) -> Bool {
            for idx in 0..<needle.count {
                var v = scalars[offset + idx].value
                if v >= 65 && v <= 90 { v += 32 }
                if v != needle[idx].value { return false }
            }
            return true
        }

        private static let namedEntities: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "nbsp": "\u{00A0}", "ndash": "\u{2013}", "mdash": "\u{2014}",
            "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}",
            "hellip": "\u{2026}", "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}",
            "times": "\u{00D7}", "divide": "\u{00F7}", "plusmn": "\u{00B1}",
            "le": "\u{2264}", "ge": "\u{2265}", "ne": "\u{2260}", "rarr": "\u{2192}", "larr": "\u{2190}",
        ]

        private static func decodeEntities(_ text: String) -> String {
            guard text.contains("&") else { return text }
            let scalars = Array(text.unicodeScalars)
            var out = String.UnicodeScalarView()
            out.reserveCapacity(scalars.count)
            var i = 0
            while i < scalars.count {
                if scalars[i] == "&" {
                    var semi = i + 1
                    while semi < scalars.count, semi - i <= 16, scalars[semi] != ";", scalars[semi] != "&", !isHTMLSpace(scalars[semi]) {
                        semi += 1
                    }
                    if semi < scalars.count, scalars[semi] == ";", semi > i + 1 {
                        let token = String(String.UnicodeScalarView(scalars[(i + 1)..<semi]))
                        if token.hasPrefix("#x") || token.hasPrefix("#X"),
                            let code = UInt32(token.dropFirst(2), radix: 16),
                            let scalar = UnicodeScalar(code)
                        {
                            out.append(scalar)
                            i = semi + 1
                            continue
                        } else if token.hasPrefix("#"),
                            let code = UInt32(token.dropFirst(1), radix: 10),
                            let scalar = UnicodeScalar(code)
                        {
                            out.append(scalar)
                            i = semi + 1
                            continue
                        } else if let mapped = namedEntities[token] ?? namedEntities[token.lowercased()] {
                            out.append(contentsOf: mapped.unicodeScalars)
                            i = semi + 1
                            continue
                        }
                    }
                }
                out.append(scalars[i])
                i += 1
            }
            return String(out)
        }
    }

    // MARK: - Pre-conversion DOM Normalization (Google Docs, Word mso-list, Inline CSS)

    private static let boldStyleRegex = try? NSRegularExpression(
        pattern: #"font-weight\s*:\s*(bold|bolder|[6-9]00)\b"#, options: [.caseInsensitive])
    private static let normalWeightRegex = try? NSRegularExpression(
        pattern: #"font-weight\s*:\s*(normal|[1-5]00)\b"#, options: [.caseInsensitive])
    private static let italicStyleRegex = try? NSRegularExpression(
        pattern: #"font-style\s*:\s*italic"#, options: [.caseInsensitive])
    private static let strikeStyleRegex = try? NSRegularExpression(
        pattern: #"text-decoration(-line)?\s*:[^;]*line-through"#, options: [.caseInsensitive])
    private static let wordListRegex = try? NSRegularExpression(
        pattern: #"mso-list\s*:\s*l\d+\s+level(\d+)"#, options: [.caseInsensitive])
    private static let wordIgnoreRegex = try? NSRegularExpression(
        pattern: #"mso-list\s*:\s*ignore"#, options: [.caseInsensitive])
    private static let orderedMarkerRegex = try? NSRegularExpression(
        pattern: "^[(\\s]*(\\d+|[a-z]|[ivxlc]+)[.)\u{3001}]", options: [.caseInsensitive])

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> NSTextCheckingResult? {
        guard let regex, !text.isEmpty else { return nil }
        return regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func prepareDOM(_ root: HTMLNode) {
        normalizeWordLists(in: root)
        normalizeStyles(in: root, insideHeading: false, insideCode: false)
    }

    private static func wordListLevel(_ node: HTMLNode) -> Int? {
        guard node.tagName == "p", let style = node.attr("style"),
            let match = matches(wordListRegex, in: style),
            match.range(at: 1).location != NSNotFound
        else { return nil }
        guard let level = Int((style as NSString).substring(with: match.range(at: 1))), (1...9).contains(level) else { return nil }
        return level
    }

    private static func stripWordIgnoreSpans(_ node: HTMLNode) -> String {
        var marker = ""
        var kept: [HTMLNode] = []
        for child in node.children {
            if child.tagName == "span", let style = child.attr("style"), matches(wordIgnoreRegex, in: style) != nil {
                marker += child.textContent
            } else {
                marker += stripWordIgnoreSpans(child)
                kept.append(child)
            }
        }
        node.children = kept
        return marker
    }

    private static func normalizeWordLists(in parent: HTMLNode) {
        for child in parent.children {
            normalizeWordLists(in: child)
        }
        var rebuilt: [HTMLNode] = []
        var idx = 0
        while idx < parent.children.count {
            let child = parent.children[idx]
            guard wordListLevel(child) != nil else {
                rebuilt.append(child)
                idx += 1
                continue
            }
            var group: [HTMLNode] = []
            while idx < parent.children.count {
                let candidate = parent.children[idx]
                if wordListLevel(candidate) != nil {
                    group.append(candidate)
                    idx += 1
                } else if case .text(let s) = candidate.kind, s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    idx += 1
                } else {
                    break
                }
            }
            var stack: [(level: Int, list: HTMLNode)] = []
            for itemParagraph in group {
                let level = wordListLevel(itemParagraph) ?? 1
                let marker = stripWordIgnoreSpans(itemParagraph)
                let li = HTMLNode(kind: .element("li"))
                for c in itemParagraph.children { li.appendChild(c) }
                while let last = stack.last, last.level > level { stack.removeLast() }
                if stack.last == nil || (stack.last?.level ?? 0) < level {
                    let isOrdered = matches(orderedMarkerRegex, in: marker.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
                    let list = HTMLNode(kind: .element(isOrdered ? "ol" : "ul"))
                    if let cur = stack.last {
                        let hostLi: HTMLNode
                        if let existingLi = cur.list.children.last(where: { $0.tagName == "li" }) {
                            hostLi = existingLi
                        } else {
                            let newLi = HTMLNode(kind: .element("li"))
                            cur.list.appendChild(newLi)
                            hostLi = newLi
                        }
                        hostLi.appendChild(list)
                    } else {
                        rebuilt.append(list)
                    }
                    stack.append((level, list))
                }
                stack[stack.count - 1].list.appendChild(li)
            }
        }
        parent.children = rebuilt
    }

    private static func normalizeStyles(in node: HTMLNode, insideHeading: Bool, insideCode: Bool) {
        let name = node.tagName ?? ""
        let nowHeading = insideHeading || ["h1", "h2", "h3", "h4", "h5", "h6"].contains(name)
        let nowCode = insideCode || ["pre", "code", "kbd", "samp"].contains(name)

        var newChildren: [HTMLNode] = []
        for child in node.children {
            normalizeStyles(in: child, insideHeading: nowHeading, insideCode: nowCode)
            let cName = child.tagName ?? ""
            // Google Docs wraps the entire clipboard in <b id="docs-internal-guid-..." style="font-weight:normal;">
            if cName == "b" || cName == "strong" {
                let id = child.attr("id") ?? ""
                let style = child.attr("style") ?? ""
                if id.hasPrefix("docs-internal-guid") || matches(normalWeightRegex, in: style) != nil {
                    for grand in child.children {
                        newChildren.append(grand)
                    }
                    continue
                }
            }
            if !nowCode, cName == "span", let style = child.attr("style"), !style.isEmpty {
                var target = child
                if matches(strikeStyleRegex, in: style) != nil {
                    target = wrapChildren(of: target, with: "del")
                }
                if matches(italicStyleRegex, in: style) != nil {
                    target = wrapChildren(of: target, with: "em")
                }
                if !nowHeading, matches(boldStyleRegex, in: style) != nil {
                    target = wrapChildren(of: target, with: "strong")
                }
                newChildren.append(target)
                continue
            }
            newChildren.append(child)
        }
        node.children = newChildren
    }

    private static func wrapChildren(of node: HTMLNode, with tag: String) -> HTMLNode {
        let wrapper = HTMLNode(kind: .element(tag))
        for child in node.children { wrapper.appendChild(child) }
        node.children = [wrapper]
        return node
    }

    // MARK: - Block & Inline Markdown Rendering

    private static let droppedTags: Set<String> = [
        "script", "style", "head", "meta", "link", "title", "svg", "button", "nav",
    ]
    private static let blockTags: Set<String> = [
        "p", "div", "section", "article", "main", "header", "footer", "figure", "figcaption",
        "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote", "pre", "table", "hr", "details", "summary",
    ]

    private static func extractTexMath(from node: HTMLNode) -> (tex: String, display: Bool)? {
        guard let name = node.tagName else { return nil }
        let cls = (node.attr("class") ?? "").lowercased()
        let isDisplay =
            cls.contains("katex-display") || cls.contains("math-display")
            || node.attr("display")?.lowercased() == "block"

        if let direct = node.attr("data-latex") ?? node.attr("data-tex") ?? node.attr("data-math"),
            !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return (direct.trimmingCharacters(in: .whitespacesAndNewlines), isDisplay)
        }

        let isMathContainer = name == "math" || cls.contains("katex") || cls.contains("mathjax")
        guard isMathContainer else { return nil }

        if let annotation = findTexAnnotation(in: node) {
            let trimmed = annotation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return (trimmed, isDisplay)
            }
        }
        return nil
    }

    private static func findTexAnnotation(in node: HTMLNode) -> String? {
        if node.tagName == "annotation" {
            let enc = (node.attr("encoding") ?? "").lowercased()
            if enc.isEmpty || enc.contains("tex") {
                return node.textContent
            }
        }
        for child in node.children {
            if let found = findTexAnnotation(in: child) { return found }
        }
        return nil
    }

    private static func renderBlockChildren(of node: HTMLNode) -> String {
        var blocks: [String] = []
        var inlineRun = ""

        func flushInline() {
            let text = normalizeInlineWhitespace(inlineRun)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(text)
            }
            inlineRun = ""
        }

        for child in node.children {
            let name = child.tagName
            if let name, droppedTags.contains(name) { continue }
            if let math = extractTexMath(from: child), math.display {
                flushInline()
                blocks.append("$$\n\(math.tex)\n$$")
                continue
            }
            if let name, blockTags.contains(name) {
                flushInline()
                let block = renderBlock(child, name: name)
                if !block.isEmpty {
                    blocks.append(block)
                }
            } else {
                inlineRun += renderInline(child)
            }
        }
        flushInline()
        return blocks.joined(separator: "\n\n")
    }

    private static func renderBlock(_ element: HTMLNode, name: String) -> String {
        if let math = extractTexMath(from: element) {
            return math.display ? "$$\n\(math.tex)\n$$" : "$\(math.tex)$"
        }
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let level = Int(String(name.dropFirst())) ?? 1
            let text = normalizeInlineWhitespace(renderInlineChildren(of: element))
                .replacingOccurrences(of: "\n", with: " ")
            return text.isEmpty ? "" : String(repeating: "#", count: level) + " " + text
        case "p", "summary", "figcaption":
            return renderBlockChildren(of: element)
        case "hr":
            return "---"
        case "blockquote":
            let inner = renderBlockChildren(of: element)
            guard !inner.isEmpty else { return "" }
            return inner.components(separatedBy: "\n")
                .map { $0.isEmpty ? ">" : "> " + $0 }
                .joined(separator: "\n")
        case "pre":
            return renderPre(element)
        case "ul", "ol":
            return renderList(element, ordered: name == "ol")
        case "table":
            return renderTable(element)
        case "li":
            return "- " + normalizeInlineWhitespace(renderInlineChildren(of: element))
        default:
            return renderBlockChildren(of: element)
        }
    }

    private static func tickDelimiter(for code: String, minimum: Int) -> String {
        var length = minimum
        var run = 0
        for ch in code.utf8 {
            run = ch == 96 ? run + 1 : 0
            length = max(length, run + 1)
        }
        return String(repeating: "`", count: length)
    }

    private static func renderPre(_ element: HTMLNode) -> String {
        var codeHost = element
        if let code = element.children.first(where: { $0.tagName == "code" }) {
            codeHost = code
        }
        var language =
            element.attr("data-language") ?? element.attr("data-lang")
            ?? codeHost.attr("data-language") ?? codeHost.attr("data-lang") ?? ""
        if language.isEmpty {
            let classAttr = (codeHost.attr("class") ?? "") + " " + (element.attr("class") ?? "")
            for token in classAttr.components(separatedBy: .whitespaces) {
                if token.hasPrefix("language-") {
                    language = String(token.dropFirst("language-".count))
                    break
                } else if token.hasPrefix("lang-") {
                    language = String(token.dropFirst("lang-".count))
                    break
                }
            }
        }
        let code = preText(of: element).trimmingCharacters(in: .newlines)
        let fence = tickDelimiter(for: code, minimum: 3)
        language = String(language.prefix { !$0.isWhitespace && $0 != "`" })
        return "\(fence)\(language)\n\(code)\n\(fence)"
    }

    /// Extracts literal text inside `<pre>`, turning `<br>` and block-line wrappers
    /// (`<div>`, `<p>`, `<span class="line">` separated by block boundaries) from
    /// Feishu, Notion, and Monaco editors into real line breaks.
    private static func preText(of node: HTMLNode) -> String {
        switch node.kind {
        case .text(let s):
            return s
        case .root, .element:
            if let name = node.tagName {
                if droppedTags.contains(name) { return "" }
                if name == "br" { return "\n" }
            }
            var out = ""
            let lineTags: Set<String> = ["div", "p", "li", "tr"]
            for (index, child) in node.children.enumerated() {
                let cName = child.tagName ?? ""
                let isLine = lineTags.contains(cName) || (cName == "span" && child.attr("class")?.split(whereSeparator: { $0.isWhitespace }).contains("line") == true)
                if isLine, !out.isEmpty, !out.hasSuffix("\n") {
                    out.append("\n")
                }
                out += preText(of: child)
                if isLine, index + 1 < node.children.count, !out.hasSuffix("\n") {
                    let next = node.children[index + 1]
                    if case .text(let s) = next.kind, s.hasPrefix("\n") {
                        // Already followed by a newline text node
                    } else {
                        out.append("\n")
                    }
                }
            }
            return out
        }
    }

    private static func extractLeadingCheckbox(from item: HTMLNode) -> String? {
        for child in item.children {
            if case .text(let s) = child.kind {
                if s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                return nil
            }
            if child.tagName == "input", child.attr("type")?.lowercased() == "checkbox" {
                let checked =
                    child.attributes.keys.contains("checked")
                    || child.attr("aria-checked")?.lowercased() == "true"
                return checked ? "[x] " : "[ ] "
            }
            if child.tagName == "p" || child.tagName == "div" || child.tagName == "label" {
                return extractLeadingCheckbox(from: child)
            }
            return nil
        }
        return nil
    }

    private static func renderList(_ element: HTMLNode, ordered: Bool, indent: String = "") -> String {
        var lines: [String] = []
        var counter = Int(element.attr("start") ?? "") ?? 1
        if !(0...999_999_999).contains(counter) { counter = 1 }
        for item in element.children where item.tagName == "li" {
            let baseMarker = ordered ? "\(counter). " : "- "
            counter += 1
            let checkbox = extractLeadingCheckbox(from: item) ?? ""
            let marker = baseMarker + checkbox
            let childIndent = indent + String(repeating: " ", count: baseMarker.count)

            var pieces: [(isBlock: Bool, text: String)] = []
            var inlineRun = ""
            func flushInline() {
                let text = normalizeInlineWhitespace(inlineRun)
                if !text.isEmpty { pieces.append((false, text)) }
                inlineRun = ""
            }

            for grand in item.children {
                let grandName = grand.tagName
                if let grandName, droppedTags.contains(grandName) { continue }
                if grandName == "input", grand.attr("type")?.lowercased() == "checkbox" { continue }
                if let grandName, grandName == "ul" || grandName == "ol" {
                    flushInline()
                    pieces.append((true, renderList(grand, ordered: grandName == "ol", indent: childIndent)))
                } else if let grandName, grandName == "p" || grandName == "div" {
                    inlineRun += " " + renderInlineChildren(of: grand, skipCheckboxInputs: true)
                } else if let grandName, blockTags.contains(grandName) {
                    let block = renderBlock(grand, name: grandName)
                    if !block.isEmpty {
                        flushInline()
                        pieces.append(
                            (true, block.components(separatedBy: "\n").map { childIndent + $0 }.joined(separator: "\n")))
                    }
                } else {
                    inlineRun += renderInline(grand, skipCheckboxInputs: true)
                }
            }
            flushInline()

            if let first = pieces.first, !first.isBlock {
                lines.append(indent + marker + first.text)
                pieces.removeFirst()
            } else {
                lines.append(indent + String(marker.dropLast()))
            }
            for piece in pieces {
                if piece.isBlock {
                    lines.append(piece.text)
                } else {
                    lines.append(piece.text.components(separatedBy: "\n").map { childIndent + $0 }.joined(separator: "\n"))
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func renderTable(_ element: HTMLNode) -> String {
        var rows: [[String]] = []
        var headerCellCount = 0

        func collectRows(in node: HTMLNode) {
            for child in node.children {
                guard let name = child.tagName else { continue }
                if name == "tr" {
                    var cells: [String] = []
                    var isHeader = false
                    for cell in child.children {
                        guard let cellName = cell.tagName, cellName == "td" || cellName == "th" else { continue }
                        if cellName == "th" { isHeader = true }
                        let text = normalizeInlineWhitespace(renderInlineChildren(of: cell))
                            .replacingOccurrences(of: "|", with: "\\|")
                            .replacingOccurrences(of: "\n", with: " ")
                        cells.append(text)
                    }
                    if !cells.isEmpty {
                        if isHeader, rows.isEmpty { headerCellCount = cells.count }
                        rows.append(cells)
                    }
                } else if name == "thead" || name == "tbody" || name == "tfoot" {
                    collectRows(in: child)
                }
            }
        }
        collectRows(in: element)

        guard !rows.isEmpty else { return "" }
        let columnCount = rows.map(\.count).max() ?? 0
        guard columnCount > 0 else { return "" }
        if headerCellCount == 0 { headerCellCount = columnCount }

        var lines: [String] = []
        for (index, row) in rows.enumerated() {
            var cells = row
            while cells.count < columnCount { cells.append("") }
            lines.append("| " + cells.joined(separator: " | ") + " |")
            if index == 0 {
                lines.append("|" + Array(repeating: " --- |", count: columnCount).joined())
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func renderInlineChildren(of element: HTMLNode, skipCheckboxInputs: Bool = false) -> String {
        var result = ""
        for child in element.children {
            result += renderInline(child, skipCheckboxInputs: skipCheckboxInputs)
        }
        return result
    }

    private static func encodeMarkdownDestination(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var out = ""
        for scalar in trimmed.unicodeScalars {
            if scalar == " " {
                out += "%20"
            } else if scalar == "(" {
                out += "%28"
            } else if scalar == ")" {
                out += "%29"
            } else if scalar.value > 0x7E || scalar.value < 0x20 {
                let s = String(scalar)
                out += s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private static func renderInline(_ node: HTMLNode, skipCheckboxInputs: Bool = false) -> String {
        if case .text(let s) = node.kind {
            return s
        }
        guard let name = node.tagName else {
            return renderInlineChildren(of: node, skipCheckboxInputs: skipCheckboxInputs)
        }
        if droppedTags.contains(name) { return "" }
        if skipCheckboxInputs, name == "input", node.attr("type")?.lowercased() == "checkbox" {
            return ""
        }
        if let math = extractTexMath(from: node) {
            return math.display ? "\u{2028}$$\n\(math.tex)\n$$\u{2028}" : "$\(math.tex)$"
        }
        let cls = (node.attr("class") ?? "").lowercased()
        if cls.contains("katex-html") {
            return ""
        }

        switch name {
        case "br":
            return "\u{2028}"
        case "strong", "b":
            let inner = normalizeInlineWhitespace(renderInlineChildren(of: node))
            return inner.isEmpty ? "" : "**\(inner)**"
        case "em", "i":
            let inner = normalizeInlineWhitespace(renderInlineChildren(of: node))
            return inner.isEmpty ? "" : "*\(inner)*"
        case "del", "s", "strike":
            let inner = normalizeInlineWhitespace(renderInlineChildren(of: node))
            return inner.isEmpty ? "" : "~~\(inner)~~"
        case "mark":
            let inner = normalizeInlineWhitespace(renderInlineChildren(of: node))
            return inner.isEmpty ? "" : "==\(inner)=="
        case "code", "kbd", "samp":
            let inner = node.textContent
            guard !inner.isEmpty else { return "" }
            let delimiter = tickDelimiter(for: inner, minimum: 1)
            let padded = inner.hasPrefix("`") || inner.hasSuffix("`") ? " \(inner) " : inner
            return "\(delimiter)\(padded)\(delimiter)"
        case "li":
            let inner = normalizeInlineWhitespace(renderInlineChildren(of: node))
            return inner.isEmpty ? "" : inner + " "
        case "a":
            let inner = normalizeInlineWhitespace(renderInlineChildren(of: node))
            let rawHref = node.attr("href") ?? ""
            if rawHref.isEmpty || rawHref.hasPrefix("#") { return inner }
            let href = encodeMarkdownDestination(rawHref)
            return inner.isEmpty ? "" : "[\(inner)](\(href))"
        case "img":
            let rawSrc = node.attr("src") ?? ""
            guard !rawSrc.isEmpty, !rawSrc.lowercased().hasPrefix("data:") else { return "" }
            let src = encodeMarkdownDestination(rawSrc)
            let alt = node.attr("alt") ?? ""
            return "![\(alt)](\(src))"
        default:
            return renderInlineChildren(of: node, skipCheckboxInputs: skipCheckboxInputs)
        }
    }

    private static func normalizeInlineWhitespace(_ text: String) -> String {
        var result = ""
        var pendingSpace = false
        for char in text {
            if char == "\u{2028}" {
                while result.hasSuffix(" ") { result.removeLast() }
                result.append("\n")
                pendingSpace = false
            } else if char.isWhitespace {
                pendingSpace = !result.isEmpty && !result.hasSuffix("\n")
            } else {
                if pendingSpace { result.append(" ") }
                pendingSpace = false
                result.append(char)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
