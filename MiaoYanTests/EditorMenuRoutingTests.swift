import MiaoYanCore
import WebKit
import XCTest

@testable import MiaoYan

/// The storyboard's Format menu targets a stand-in EditTextView that sits in
/// no window. Bold, Italic and the rest must reach the window's editor; acting
/// on the stand-in did nothing, because it never has focus.
final class EditorMenuRoutingTests: XCTestCase {
    @MainActor
    func testFormatMenuOnTheStandInFormatsTheWindowEditor() {
        let dir = URL(fileURLWithPath: "/tmp/miaoyan-menu-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("note.md")
        try? "word".write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: dir, label: "menu", isRoot: true))
        note.content = NSMutableAttributedString(string: "word")

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = editor
        editor.publishStorage(NSAttributedString(string: "word"), owner: note)
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 0, length: 4))

        let standIn = EditTextView(frame: .zero)
        standIn.configureOnLoad()
        let previous = EditorMenuManager.windowEditor
        EditorMenuManager.windowEditor = { editor }
        defer { EditorMenuManager.windowEditor = previous }

        standIn.boldMenu(NSMenuItem())

        XCTAssertEqual(editor.string, "**word**")
        XCTAssertEqual(standIn.string, "")
    }

    /// The spelling choices start off, and one turned on in Edit > Spelling
    /// and Grammar is still on in the editor of the next launch. A Mac whose
    /// global domain refuses the checks reports them off whatever is set, so
    /// the test's editor keeps the values it is given.
    @MainActor
    func testSpellingChoicesStartOffAndSurviveALaunch() {
        final class Editor: EditTextView {
            private var spelling = false
            private var grammar = false
            override var isContinuousSpellCheckingEnabled: Bool {
                get { spelling }
                set { spelling = newValue }
            }
            override var isGrammarCheckingEnabled: Bool {
                get { grammar }
                set { grammar = newValue }
            }
        }
        let keys = ["checksSpelling", "checksGrammar", "correctsSpelling"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        defer { zip(keys, saved).forEach { UserDefaults.standard.set($1, forKey: $0) } }
        func launchedEditor() -> EditTextView {
            let editor = Editor(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            editor.configureOnLoad()
            return editor
        }
        func choices(_ editor: EditTextView) -> [Bool] {
            [editor.isContinuousSpellCheckingEnabled, editor.isGrammarCheckingEnabled, editor.isAutomaticSpellingCorrectionEnabled]
        }

        let first = launchedEditor()
        XCTAssertEqual(choices(first), [false, false, false])
        first.toggleContinuousSpellChecking(nil)
        XCTAssertEqual(choices(launchedEditor()), [true, false, false])
        first.toggleGrammarChecking(nil)
        first.toggleAutomaticSpellingCorrection(nil)
        XCTAssertEqual(choices(launchedEditor()), [true, true, true])
        first.toggleContinuousSpellChecking(nil)
        XCTAssertEqual(choices(launchedEditor()), [false, true, true])
    }

    /// Both fields of the find bar began their text on the capsule's edge.
    @MainActor
    func testTheFindBarsTextStartsInsideItsFields() throws {
        let bar = PreviewSearchBar(frame: NSRect(x: 0, y: 0, width: 360, height: 76))
        let fields = bar.subviews.compactMap { $0 as? NSSearchField }
        XCTAssertEqual(fields.count, 2)
        for field in fields {
            let text = try XCTUnwrap(field.cell).drawingRect(forBounds: NSRect(x: 0, y: 0, width: 180, height: 26))
            XCTAssertEqual(text.minX, SearchFieldCell.padding)
            XCTAssertEqual(text.maxX, 180 - SearchFieldCell.padding)
        }
    }

    /// Return in the replace field went to nothing and Escape left the bar
    /// open: the field had no delegate. Typing there must not search again,
    /// and Command-Delete there must not clear the search.
    @MainActor
    func testReplaceFieldReplacesOnReturnAndClosesOnEscape() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        let bar = PreviewSearchBar(frame: NSRect(x: 0, y: 0, width: 360, height: 76))
        window.contentView?.addSubview(bar)
        var calls: [String] = []
        bar.onSearch = { calls.append("search \($0)") }
        bar.onNext = { calls.append("next") }
        bar.onReplace = { calls.append("replace \($0)") }
        bar.onClose = { calls.append("close") }
        bar.setMode(.replace)
        bar.setSearchText("old")
        bar.updateMatchInfo(current: 1, total: 2)
        let field = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSSearchField }.first { $0.placeholderString == I18n.str("Replace") })
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        calls = []

        editor.insertText("new", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(calls, [])
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(calls, ["replace new"])
        bar.updateMatchInfo(current: 0, total: 0)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(calls, ["replace new"], "nothing left to replace")
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(calls, ["replace new", "close"])

        let commandDelete = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51))
        XCTAssertTrue(bar.performKeyEquivalent(with: commandDelete), "or the menu's Command-Delete deletes the note")
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(bar.searchText, "old")

        for (name, label) in [("icon_replace", "Replace"), ("icon_replace_all", "Replace All")] {
            let button = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == I18n.str(label) })
            XCTAssertEqual(button.accessibilityLabel(), I18n.str(label))
            let image = try XCTUnwrap(NSImage(named: name))
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size, NSSize(width: 16, height: 16))
        }
    }

    /// File > Single Mode targets the Application scene's stand-in
    /// ViewController, whose outlets are nil. Its panel callback reloaded on
    /// that stand-in and trapped on `storageOutlineView` as soon as a folder
    /// was picked (#572). The stand-in has nothing to reload and must return.
    @MainActor
    func testSingleModeReloadOnTheStandInDoesNotTrap() {
        let standIn = ViewController()
        XCTAssertNil(standIn.storageOutlineView)
        standIn.reloadForSingleMode()
        XCTAssertNil(standIn.storageOutlineView)
    }

    /// Clean Unused Attachments is Shift-Option-Command-Delete. The storyboard
    /// stored Control-Option-Command and two windows rewrote it at runtime,
    /// one of them only while validating; the storyboard now holds the keys.
    func testCleanUnusedAttachmentsIsShiftOptionCommandDeleteInTheStoryboard() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let xml = try String(contentsOf: root.appendingPathComponent("Resources/Localization/Base.lproj/Main.storyboard"), encoding: .utf8)
        let item = try XCTUnwrap(xml.range(of: "identifier=\"cleanAttachmentsMenu\""))
        let storyboard = try XMLDocument(xmlString: xml)
        XCTAssertEqual(try storyboard.nodes(forXPath: "//menu[@identifier='fileMenu']/items/menuItem[@identifier='cleanAttachmentsMenu']").count, 1)
        XCTAssertFalse(xml.contains("selector=\"showOpenSourceLicenses:\""))
        let end = try XCTUnwrap(xml.range(of: "</menuItem>", range: item.upperBound..<xml.endIndex))
        let entry = String(xml[item.upperBound..<end.lowerBound])
        XCTAssertTrue(entry.contains("<modifierMask key=\"keyEquivalentModifierMask\" shift=\"YES\" option=\"YES\" command=\"YES\"/>"), entry)
    }

    /// A context menu's key equivalents never fire on their own; a shortcut
    /// it shows works only through a main-menu item with the same keys or a
    /// key handler. Copy Path showed Option-Command-C and did nothing.
    /// Each shown shortcut without a main-menu twin needs a handler in the
    /// window or in AppDelegate's app-wide monitor.
    func testEveryContextMenuShortcutHasAKeyHandler() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func read(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        let xml = try read("Resources/Localization/Base.lproj/Main.storyboard")
        let storyboardWindow = try read("Controllers/ViewController+Action.swift") + (try read("Views/NotesTableView.swift"))
        let appWide = try read("Controllers/AppDelegate.swift")

        struct Shortcut {
            let key: String
            let mods: Set<String>
            let title: String
        }
        func shortcuts(in text: String) throws -> [Shortcut] {
            let item = try NSRegularExpression(pattern: #"<menuItem title="([^"]+)"[^>]*keyEquivalent="([A-Za-z])"[^>]*>(.*?)</menuItem>"#, options: [.dotMatchesLineSeparators])
            return item.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                guard let title = Range(match.range(at: 1), in: text), let key = Range(match.range(at: 2), in: text),
                    let body = Range(match.range(at: 3), in: text)
                else { return nil }
                let character = String(text[key])
                let entry = String(text[body])
                var mods: Set<String> = character == character.uppercased() ? ["shift"] : []
                if let mask = entry.range(of: #"keyEquivalentModifierMask"[^/]*"#, options: .regularExpression) {
                    for mod in ["command", "option", "control", "shift"] where entry[mask].contains("\(mod)=\"YES\"") { mods.insert(mod) }
                } else {
                    mods.insert("command")
                }
                return Shortcut(key: character.lowercased(), mods: mods, title: String(text[title]))
            }
        }

        let mainStart = try XCTUnwrap(xml.range(of: "key=\"mainMenu\""))
        let mainEnd = try XCTUnwrap(xml.range(of: "</scene>", range: mainStart.upperBound..<xml.endIndex))
        let mainKeys = Set(try shortcuts(in: String(xml[mainStart.lowerBound..<mainEnd.lowerBound])).map { "\($0.key)|\($0.mods.sorted())" })
        let contextStart = try XCTUnwrap(xml.range(of: "<menu id=\"AaK-Xd-i52\">"))
        let contextEnd = try XCTUnwrap(xml.range(of: "</menu>", range: contextStart.upperBound..<xml.endIndex))

        func flags(_ list: String) -> Set<String> {
            Set(list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ".", with: "") })
        }
        let appWideCase = try NSRegularExpression(pattern: #"key == "([a-z])",[^\n]*\n\s*flags == \[([^\]]+)\]"#)
        func handled(_ key: String, _ mods: Set<String>, by regex: NSRegularExpression, in text: String) -> Bool {
            regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
                guard let k = Range(match.range(at: 1), in: text), let f = Range(match.range(at: 2), in: text) else { return false }
                return text[k].lowercased() == key && flags(String(text[f])) == mods
            }
        }
        let storyboardLines = storyboardWindow.components(separatedBy: "\n")
        func handledInStoryboardWindow(_ key: String, _ mods: Set<String>) -> Bool {
            storyboardLines.indices.contains { index in
                // An `if` may wrap onto the next line.
                let text = storyboardLines[index..<min(index + 2, storyboardLines.count)].joined(separator: " ")
                guard text.contains("keyCode == kVK_ANSI_\(key.uppercased())") else { return false }
                return ["command", "option", "control", "shift"].allSatisfy { mod in
                    let required = text.range(of: #"(?<!!)event\.modifierFlags\.contains\(\.\#(mod)\)"#, options: .regularExpression) != nil
                    return required == mods.contains(mod)
                }
            }
        }

        let context = try shortcuts(in: String(xml[contextStart.lowerBound..<contextEnd.lowerBound]))
        XCTAssertFalse(context.isEmpty)
        for shortcut in context where !mainKeys.contains("\(shortcut.key)|\(shortcut.mods.sorted())") {
            let global = handled(shortcut.key, shortcut.mods, by: appWideCase, in: appWide)
            XCTAssertTrue(global || handledInStoryboardWindow(shortcut.key, shortcut.mods), shortcut.title)
        }
    }

    /// The note list's context menu lives in the Editor scene, and an action
    /// wired to an object of another scene reaches nothing: MiaoYan PPT pointed
    /// at the Application scene's stand-in ViewController and showed greyed
    /// out in 4.5.0 (#571). Every item must target an object of its own scene.
    func testNoteListContextMenuTargetsItsOwnScene() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let xml = try String(contentsOf: root.appendingPathComponent("Resources/Localization/Base.lproj/Main.storyboard"), encoding: .utf8)
        let menuStart = try XCTUnwrap(xml.range(of: "<menu id=\"AaK-Xd-i52\">"))
        let sceneStart = try XCTUnwrap(xml.range(of: "<scene ", options: .backwards, range: xml.startIndex..<menuStart.lowerBound))
        let sceneEnd = try XCTUnwrap(xml.range(of: "</scene>", range: menuStart.upperBound..<xml.endIndex))
        let scene = String(xml[sceneStart.lowerBound..<sceneEnd.upperBound])
        let menu = String(xml[menuStart.lowerBound..<sceneEnd.lowerBound])

        func captures(_ pattern: String, in text: String) throws -> [String] {
            let regex = try NSRegularExpression(pattern: pattern)
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range(at: 1), in: text).map { String(text[$0]) }
            }
        }
        let sceneIDs = Set(try captures(" id=\"([^\"]+)\"", in: scene))
        let actions = try captures("<action selector=\"([^\"]+:)\" target=\"[^\"]+\"", in: menu)
        XCTAssertTrue(actions.contains("toggleMagicPPT:"))
        for (action, target) in zip(actions, try captures("<action selector=\"[^\"]+\" target=\"([^\"]+)\"", in: menu)) {
            XCTAssertTrue(sceneIDs.contains(target), "\(action) targets \(target), outside the note list's scene")
        }
    }

    // MARK: - TextFormatter

    @MainActor
    private func makeEditor(_ text: String) -> (EditTextView, Note) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("miaoyan-formatter-\(UUID().uuidString)")
        let note = Note(url: dir.appendingPathComponent("note.md"), with: Project(url: dir, label: "formatter", isRoot: true))
        note.content = NSMutableAttributedString(string: text)
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.publishStorage(NSAttributedString(string: text), owner: note)
        return (editor, note)
    }

    /// Return after "- [x] done" started "- [x] ", a task already ticked.
    @MainActor
    func testReturnAfterACheckedTaskStartsAnUncheckedOne() {
        for (text, expected) in [
            ("- [x] done", "- [x] done\n- [ ] "),
            ("  - [X] done", "  - [X] done\n  - [ ] "),
            ("- [ ] open", "- [ ] open\n- [ ] "),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            TextFormatter(textView: editor, note: note, shouldScanMarkdown: false).newLine()
            XCTAssertEqual(editor.string, expected, text)
        }
    }

    /// Command-T replaced the line's first six characters with a task
    /// marker: "  - [x] a" became "- [ ] ] a". Only the box flips now.
    @MainActor
    func testToggleTodoFlipsOnlyTheTaskBox() {
        for (text, expected) in [
            ("  - [x] a", "  - [ ] a"),
            ("  - [ ] a", "  - [x] a"),
            ("- [X] a", "- [ ] a"),
            ("1. [ ] b", "1. [x] b"),
            ("plain", "- [ ] plain"),
            ("text - [ ] not a task", "- [ ] text - [ ] not a task"),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: 2, length: 1))
            TextFormatter(textView: editor, note: note).toggleTodo()
            XCTAssertEqual(editor.string, expected, text)
            if text.contains("[") && !text.hasPrefix("text") {
                XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 1), "the selection stays: \(text)")
            }
        }
    }

    /// Command-T on "- item" gave "- [ ] - item", and with several lines
    /// selected only the first one became a task.
    @MainActor
    func testTodoTakesAnItemsMarkerAndEverySelectedLine() {
        for (text, selection, expected) in [
            ("- item", NSRange(location: 3, length: 0), "- [ ] item"),
            ("one\n- two\nthree", NSRange(location: 0, length: 15), "- [ ] one\n- [ ] two\n- [ ] three"),
            ("- [ ] a\n- [x] b", NSRange(location: 0, length: 15), "- [x] a\n- [ ] b"),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(selection)
            TextFormatter(textView: editor, note: note).toggleTodo()
            XCTAssertEqual(editor.string, expected, text)
        }
    }

    /// Shift-Command-E in the middle of a line wrote "wo```": the fence was
    /// part of the words and the rest of the note could turn into code.
    @MainActor
    func testCodeBlockGoesOnLinesOfItsOwn() {
        for (text, selection, expected, caret) in [
            ("words\nnext", NSRange(location: 2, length: 0), "words\n\n```\n\n```\n\nnext", 11),
            ("a word here", NSRange(location: 2, length: 4), "```\na word here\n```", 3),
            ("", NSRange(location: 0, length: 0), "```\n\n```", 4),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(selection)
            TextFormatter(textView: editor, note: note).codeBlock()
            XCTAssertEqual(editor.string, expected, text)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: caret, length: 0), text)
        }
    }

    /// Format > Quick Input typed `/table` and left the Tab to the reader. It
    /// writes the template at once, without cutting the caret's line in two or
    /// writing over selected words.
    @MainActor
    func testQuickInputWritesTheTemplateAtOnce() {
        let previous = EditTextView.note
        defer { EditTextView.note = previous }
        let blocks: [(EditTextView) -> (Any) -> Void] = [
            { $0.insertTableShortcut }, { $0.insertTaskShortcut }, { $0.insertMermaidShortcut }, { $0.insertMarkmapShortcut },
            { $0.insertPlantumlShortcut }, { $0.insertFoldShortcut },
        ]
        for (index, insert) in blocks.enumerated() {
            let (editor, note) = makeEditor("some words\nnext")
            EditTextView.note = note
            editor.setSelectedRange(NSRange(location: 5, length: 5))
            insert(editor)(self)
            XCTAssertTrue(editor.string.hasPrefix("some words\n\n"), "\(index): \(editor.string)")
            XCTAssertTrue(editor.string.hasSuffix("\n\nnext"), "\(index): \(editor.string)")
            XCTAssertGreaterThan(editor.string.count, 20, "\(index): \(editor.string)")
        }
        let (editor, note) = makeEditor("see ")
        EditTextView.note = note
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        editor.insertImgShortcut(self)
        XCTAssertTrue(editor.string.hasPrefix("see <img") || editor.string.hasPrefix("see !["), editor.string)
    }

    /// The line commands of the Format menu, which only the iPhone's bar had.
    @MainActor
    func testFormatMenuMakesHeadingsListsQuotesAndDividers() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let previous = EditTextView.note
        defer { EditTextView.note = previous }
        func run(_ selector: String, tag: Int = 0) throws -> String {
            let (editor, note) = makeEditor("one\ntwo")
            EditTextView.note = note
            window.contentView = editor
            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: 0, length: 7))
            let item = NSMenuItem()
            item.tag = tag
            let action = NSSelectorFromString(selector)
            XCTAssertTrue(editor.responds(to: action), selector)
            guard editor.responds(to: action) else { return "" }
            editor.perform(action, with: item)
            return editor.string
        }
        XCTAssertEqual(try run("headingMenu:", tag: 1), "# one\n# two")
        XCTAssertEqual(try run("headingMenu:", tag: 3), "### one\n### two")
        XCTAssertEqual(try run("bulletedListMenu:"), "- one\n- two")
        XCTAssertEqual(try run("numberedListMenu:"), "1. one\n2. two")
        XCTAssertEqual(try run("quoteMenu:"), "> one\n> two")
        XCTAssertTrue(try run("dividerMenu:").contains("\n---"))

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let xml = try String(contentsOf: root.appendingPathComponent("Resources/Localization/Base.lproj/Main.storyboard"), encoding: .utf8)
        for selector in ["headingMenu:", "bulletedListMenu:", "numberedListMenu:", "quoteMenu:", "dividerMenu:"] {
            XCTAssertTrue(xml.contains("selector=\"\(selector)\" target=\"Ady-hI-5gd\""), selector)
        }
    }

    /// Command-B on bold words made "****word****", and lost the selection a
    /// second format needs. Each press is one undo step.
    @MainActor
    func testAMarkComesOffAgainKeepsTheSelectionAndUndoesInOneStep() throws {
        @MainActor
        final class Host: NSObject, NSTextViewDelegate {
            let manager = UndoManager()
            func undoManager(for view: NSTextView) -> UndoManager? { manager }
        }
        let (editor, note) = makeEditor("one\ntwo")
        let host = Host()
        host.manager.groupsByEvent = false
        editor.allowsUndo = true
        editor.delegate = host
        editor.setSelectedRange(NSRange(location: 0, length: 7))
        func press(_ mark: InlineMark) {
            host.manager.beginUndoGrouping()
            TextFormatter(textView: editor, note: note).toggle(mark)
            host.manager.endUndoGrouping()
        }
        press(.bold)
        XCTAssertEqual(editor.string, "**one**\n**two**")
        press(.italic)
        XCTAssertEqual(editor.string, "***one***\n***two***")
        press(.bold)
        XCTAssertEqual(editor.string, "*one*\n*two*")
        press(.italic)
        XCTAssertEqual(editor.string, "one\ntwo")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 7))
        host.manager.undo()
        XCTAssertEqual(editor.string, "*one*\n*two*")
        for _ in 0..<3 { host.manager.undo() }
        XCTAssertEqual(editor.string, "one\ntwo")
        XCTAssertFalse(host.manager.canUndo)
    }

    /// Command-K tested the selection against 4, the length of "[]()": an empty selection put the caret in
    /// the parentheses and a four-letter one in the brackets.
    @MainActor
    func testLinkCaretFollowsWhetherTextWasSelected() {
        var (editor, note) = makeEditor("")
        TextFormatter(textView: editor, note: note).link()
        XCTAssertEqual(editor.string, "[]()")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 0))

        (editor, note) = makeEditor("abcd")
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        TextFormatter(textView: editor, note: note).link()
        XCTAssertEqual(editor.string, "[abcd]()")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 7, length: 0))
    }

    /// "\r\n" ends a CRLF line: the caret at the end of its text sat two
    /// before the paragraph's end, which the list continuation took for the
    /// middle of the line, and an empty item measured one short. The new
    /// line was a bare "\n" until 2026-11-11; it keeps the note's CRLF now,
    /// as the iPhone editor always did, so one note has one line ending.
    @MainActor
    func testListContinuesOnCRLFLines() {
        for (text, caret, expected) in [
            ("- a\r\n- b", 3, "- a\r\n- \r\n- b"),
            ("1. a\r\nx", 4, "1. a\r\n2. \r\nx"),
            ("- [x] a\r\nx", 7, "- [x] a\r\n- [ ] \r\nx"),
            ("- a\r\n- \r\nend", 7, "- a\r\n\r\nend"),
            ("> a\r\nx", 3, "> a\r\n> \r\nx"),
            ("\u{2022} a\r\nx", 3, "\u{2022} a\r\n\u{2022} \r\nx"),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: caret, length: 0))
            TextFormatter(textView: editor, note: note, shouldScanMarkdown: false).newLine()
            XCTAssertEqual(editor.string, expected, text.debugDescription)
        }
    }

    /// Return at the end of `text`, or at `caret`, through the editor.
    @MainActor
    private func pressReturn(_ text: String, at caret: Int? = nil) -> (String, NSRange) {
        let (editor, note) = makeEditor(text)
        editor.setSelectedRange(NSRange(location: caret ?? (text as NSString).length, length: 0))
        TextFormatter(textView: editor, note: note, shouldScanMarkdown: false).newLine()
        return (editor.string, editor.selectedRange())
    }

    /// `- name:` in a YAML block got a `- ` on the next line; inside a
    /// fenced block Return is a plain newline, keeping the line's indent.
    @MainActor
    func testReturnInAFencedCodeBlockContinuesNoList() {
        let yaml = "```yaml\n- name: a\n  - b\n> c\n```\n"
        let ns = yaml as NSString
        for (line, insertion) in [("- name: a", "\n"), ("  - b", "\n  "), ("> c", "\n")] {
            let caret = NSMaxRange(ns.range(of: line))
            let (text, selection) = pressReturn(yaml, at: caret)
            XCTAssertEqual(text, ns.replacingCharacters(in: NSRange(location: caret, length: 0), with: insertion), line)
            XCTAssertEqual(selection, NSRange(location: caret + (insertion as NSString).length, length: 0), line)
        }
        XCTAssertEqual(pressReturn(yaml + "- after").0, yaml + "- after\n- ")
    }

    /// The Mac continued `> ` but not `1) `, the iPhone the other way round;
    /// both continue both now, a quote at its depth, and an empty quote line
    /// ends the quote as an empty item ends its list.
    @MainActor
    func testReturnContinuesQuotesAndParenthesisNumbers() {
        for (text, expected) in [
            ("1) one", "1) one\n2) "),
            ("  9) nine", "  9) nine\n  10) "),
            ("> quoted", "> quoted\n> "),
            ("> > deeper", "> > deeper\n> > "),
            ("> - quoted item", "> - quoted item\n> - "),
            ("> - [x] quoted task", "> - [x] quoted task\n> - [ ] "),
        ] {
            let (result, selection) = pressReturn(text)
            XCTAssertEqual(result, expected, text)
            XCTAssertEqual(selection, NSRange(location: (expected as NSString).length, length: 0), text)
        }
        XCTAssertEqual(pressReturn("> a\n> > ").0, "> a\n")
        XCTAssertEqual(pressReturn("> a\n> \nend", at: 6).0, "> a\n\nend")
        XCTAssertEqual(pressReturn("> a\n> \nend", at: 6).1, NSRange(location: 4, length: 0))
    }

    /// The same Return through MiaoYanCore, which the iPhone editor runs,
    /// and through the Mac editor gives the same text and caret.
    @MainActor
    func testReturnMatchesTheCoreRuleTheIPhoneRuns() {
        let cases: [(String, Int?)] = [
            ("- one", nil), ("* one", nil), ("+ one", nil), ("9. nine", nil), ("1) one", nil),
            ("- [x] done", nil), ("1. [ ] box", nil), ("\t- tab", nil), ("  - nested", nil),
            ("> quoted", nil), ("> > deeper", nil), ("> - item", nil),
            ("- one\n- ", nil), ("> a\n> ", nil), ("2. ", nil), ("- [ ] ", nil),
            ("- one\n- two\nend", 5), ("- a\r\n- b", 3), ("- a\r\n- \r\nend", 7),
            ("```\n- a\n```", 7), ("```\n- a", nil), ("plain", nil), ("- one", 3),
        ]
        for (text, caret) in cases {
            let ns = text as NSString
            let at = caret ?? ns.length
            let core: (String, NSRange)
            if let edit = ListContinuation.edit(in: ns, caret: at) {
                core = (ns.replacingCharacters(in: edit.range, with: edit.replacement), NSRange(location: edit.caret, length: 0))
            } else {
                // No marker: the iPhone's text view types a plain "\n".
                core = (ns.replacingCharacters(in: NSRange(location: at, length: 0), with: "\n"), NSRange(location: at + 1, length: 0))
            }
            let mac = pressReturn(text, at: caret)
            XCTAssertEqual(mac.0, core.0, text.debugDescription)
            XCTAssertEqual(mac.1, core.1, text.debugDescription)
        }
    }

    /// The en dash, em dash, bullet and `| ` lines the Mac continued before
    /// MiaoYanCore took Return over still continue, and still end when empty.
    @MainActor
    func testReturnKeepsTheMacOnlyMarkers() {
        for marker in ["\u{2013}", "\u{2014}", "\u{2022}", "|"] {
            XCTAssertEqual(pressReturn("\(marker) a").0, "\(marker) a\n\(marker) ", marker)
            XCTAssertEqual(pressReturn("x\n\(marker) ").0, "x\n", marker)
            XCTAssertEqual(
                pressReturn("```\n\(marker) a\n```", at: 4 + ("\(marker) a" as NSString).length).0,
                "```\n\(marker) a\n\n```", marker)
        }
    }

    /// Tab and Shift-Tab over a selection reselect what they rewrote; the
    /// length was counted in Characters, so an emoji left the end unselected.
    @MainActor
    func testTabSelectionCoversTheWholeTextInUTF16() {
        let text = "- \u{1F600} a\n- b"
        let (editor, note) = makeEditor(text)
        editor.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
        TextFormatter(textView: editor, note: note).tab()
        XCTAssertEqual(editor.string, "  - \u{1F600} a\n  - b")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: (editor.string as NSString).length))

        TextFormatter(textView: editor, note: note).unTab()
        XCTAssertEqual(editor.string, text)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: (text as NSString).length))
    }

    /// Tab renumbers an item to "1.", which is shorter from 10 up, but the
    /// caret moved by the whole indent, so at the end of "10. item" it landed
    /// at the start of the next line.
    @MainActor
    func testTabOnATwoDigitItemKeepsTheCaretOnItsLine() {
        for (text, caret, expected, expectedCaret) in [
            ("10. item\nnext", 8, "  1. item\nnext", 9),
            ("10. item", 8, "  1. item", 9),
            ("10. item", 0, "  1. item", 2),
            ("5. a", 4, "  1. a", 6),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: caret, length: 0))
            TextFormatter(textView: editor, note: note).tab()
            XCTAssertEqual(editor.string, expected, text)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: expectedCaret, length: 0), "\(text) at \(caret)")
        }
    }

    /// Shift-Tab with the caret inside the indent took the caret to the
    /// previous line (or below zero on the first line): it stays on its line.
    @MainActor
    func testShiftTabInsideTheIndentKeepsTheCaretOnItsLine() {
        for (text, caret, expected, expectedCaret) in [
            ("  - item", 0, "- item", 0),
            ("  - item", 1, "- item", 0),
            ("x\n  - item", 2, "x\n- item", 2),
            ("x\n  - item", 3, "x\n- item", 2),
            ("  - item", 5, "- item", 3),
        ] {
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: caret, length: 0))
            TextFormatter(textView: editor, note: note).unTab()
            XCTAssertEqual(editor.string, expected, text)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: expectedCaret, length: 0), "\(text) at \(caret)")
        }
    }

    /// Tab and Shift-Tab over several lines of a CRLF note joined the lines
    /// with a bare LF.
    @MainActor
    func testTabOverLinesOfACRLFNoteKeepsCRLF() {
        let text = "- a\r\n- b\r\nc"
        let (editor, note) = makeEditor(text)
        editor.setSelectedRange(NSRange(location: 0, length: 9))
        TextFormatter(textView: editor, note: note).tab()
        XCTAssertEqual(editor.string, "  - a\r\n  - b\r\nc")
        TextFormatter(textView: editor, note: note).unTab()
        XCTAssertEqual(editor.string, text)
        XCTAssertFalse(editor.string.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    /// Under `10. ` CommonMark nests at the content column, four spaces.
    @MainActor
    func testTabUnderANumberedItemPadsToItsContentColumn() {
        for (item, padding) in [("1. item", 3), ("9. item", 3), ("10. item", 4), ("100. item", 5), ("1.  item", 4)] {
            let text = "\(item)\nnext"
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: (item as NSString).length + 1, length: 0))
            TextFormatter(textView: editor, note: note).tab()
            XCTAssertEqual(editor.string, "\(item)\n\(String(repeating: " ", count: padding))next", item)
        }
    }

    /// Shift-Tab takes back what Tab gave: four spaces under `10.`, so one
    /// press brings the line back to the margin instead of leaving a space.
    @MainActor
    func testShiftTabUnderANumberedItemTakesBackItsContentColumn() {
        for (item, padding) in [("1. item", 3), ("10. item", 4)] {
            let text = "\(item)\n\(String(repeating: " ", count: padding))next"
            let (editor, note) = makeEditor(text)
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            TextFormatter(textView: editor, note: note).unTab()
            XCTAssertEqual(editor.string, "\(item)\nnext", item)
        }
    }

    // MARK: - Find and replace

    /// An editor in a scroll view, in a window controller of its own for the find bar.
    @MainActor
    private func makeSearchEditor(_ text: String) -> (EditTextView, NSView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        let scrollView = NSScrollView(frame: container.bounds)
        let editor = EditTextView(frame: scrollView.bounds)
        scrollView.documentView = editor
        container.addSubview(scrollView)
        let controller = ViewController()
        controller.view = container
        controller.search = SearchTextField(frame: .zero)
        editor.viewDelegate = controller
        editor.publishStorage(NSAttributedString(string: text), owner: nil)
        return (editor, container)
    }

    /// Replace when the replacement still matches the search: the new text was
    /// found again at the same place, so every Replace rewrote the same word
    /// (cat to cats grew "catss") and the later matches were never reached.
    @MainActor
    func testReplaceMovesPastAReplacementThatStillMatches() {
        let (editor, container) = makeSearchEditor("cat cat cat")
        editor.showSearchBar(prefilledText: "cat", mode: .replace)
        XCTAssertTrue(editor.isSearchBarVisible)
        editor.replaceNext(with: "cats")
        XCTAssertEqual(editor.string, "cats cat cat")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 5, length: 3))
        editor.replaceNext(with: "cats")
        editor.replaceNext(with: "cats")
        XCTAssertEqual(editor.string, "cats cats cats")

        let (caseEditor, caseContainer) = makeSearchEditor("iphone and iphone")
        caseEditor.showSearchBar(prefilledText: "iphone", mode: .replace)
        caseEditor.replaceNext(with: "iPhone")
        caseEditor.replaceNext(with: "iPhone")
        XCTAssertEqual(caseEditor.string, "iPhone and iPhone")
        withExtendedLifetime((container, caseContainer)) {}
    }

    /// A lone match that the replacement still contains: Replace wrapped to the
    /// start and found the text it had just inserted, so "cat" became "catss".
    @MainActor
    func testReplaceDoesNotWrapIntoItsOwnReplacement() {
        let (editor, container) = makeSearchEditor("cat")
        editor.showSearchBar(prefilledText: "cat", mode: .replace)
        editor.replaceNext(with: "cats")
        editor.replaceNext(with: "cats")
        XCTAssertEqual(editor.string, "cats")

        // Other matches are still reached by wrapping past the inserted text.
        let (wrap, wrapContainer) = makeSearchEditor("cat dog cat")
        wrap.showSearchBar(prefilledText: "cat", mode: .replace)
        wrap.findNext()
        wrap.replaceNext(with: "cats")
        XCTAssertEqual(wrap.string, "cat dog cats")
        wrap.replaceNext(with: "cats")
        XCTAssertEqual(wrap.string, "cats dog cats")
        // A third press finds nothing outside the text Replace wrote.
        wrap.replaceNext(with: "cats")
        XCTAssertEqual(wrap.string, "cats dog cats")

        let (three, threeContainer) = makeSearchEditor("cat dog cat")
        three.showSearchBar(prefilledText: "cat", mode: .replace)
        for _ in 0..<4 { three.replaceNext(with: "cats") }
        XCTAssertEqual(three.string, "cats dog cats")
        withExtendedLifetime((container, wrapContainer, threeContainer)) {}
    }

    /// Replace All searches the new text once, on the edit itself, and leaves
    /// the matches (and the highlights) the new text holds.
    @MainActor
    func testReplaceAllLeavesTheMatchesOfTheNewText() {
        let (editor, container) = makeSearchEditor("cat dog cat")
        editor.showSearchBar(prefilledText: "cat", mode: .replace)
        editor.replaceAll(with: "cats")
        XCTAssertEqual(editor.string, "cats dog cats")
        XCTAssertTrue(isHighlighted(editor, at: 0))
        XCTAssertFalse(isHighlighted(editor, at: 5))
        XCTAssertTrue(isHighlighted(editor, at: 9))
        withExtendedLifetime(container) {}
    }

    /// Quitting in a presentation must not leave its collapsed columns in the
    /// autosaved split positions.
    @MainActor
    func testQuitInAPresentationOpensTheColumnsItHid() throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let wasPresentation = vc.sessionPresentationMode
        let wasSidebar = vc.presentationRestoresSidebar
        let wasList = vc.presentationRestoresNoteList
        let sidebarWasVisible = vc.isSidebarVisible
        let listWasVisible = vc.isNotelistVisible
        defer {
            vc.sessionPresentationMode = wasPresentation
            vc.presentationRestoresSidebar = wasSidebar
            vc.presentationRestoresNoteList = wasList
            if sidebarWasVisible { vc.showSidebar("") } else { vc.hideSidebar("") }
            if listWasVisible { vc.showNoteList("") } else { vc.hideNoteList("") }
        }
        vc.showSidebar("")
        XCTAssertTrue(vc.isSidebarVisible)
        vc.presentationRestoresSidebar = true
        vc.presentationRestoresNoteList = true
        vc.sessionPresentationMode = true
        vc.hideNoteList("")
        XCTAssertFalse(vc.isNotelistVisible)
        XCTAssertFalse(vc.isSidebarVisible)

        vc.restoreColumnsHiddenByPresentation()
        XCTAssertTrue(vc.isNotelistVisible)
        XCTAssertTrue(vc.isSidebarVisible)

        // Outside a presentation it does nothing.
        vc.sessionPresentationMode = false
        vc.hideNoteList("")
        vc.restoreColumnsHiddenByPresentation()
        XCTAssertFalse(vc.isNotelistVisible)
    }

    /// Taking the autosave name back reads the saved columns, and those of
    /// an earlier run with the list hidden closed it again.
    @MainActor
    private func forgetSavedColumns() {
        for name in [ViewController.sidebarSplitAutosaveName, ViewController.noteListSplitAutosaveName] {
            UserDefaults.standard.removeObject(forKey: "NSSplitView Subview Frames \(name)")
        }
    }

    /// I-68 on a real quit: opening the columns in applicationWillTerminate
    /// changed the window but not the saved positions, since AppKit writes
    /// them on a later turn of the run loop the quitting app never reaches.
    /// The presentation must keep its collapsed columns out of the autosave.
    @MainActor
    func testAPresentationKeepsItsCollapsedColumnsOutOfTheSavedLayout() throws {
        forgetSavedColumns()
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let sidebarWasVisible = vc.isSidebarVisible
        let listWasVisible = vc.isNotelistVisible
        defer {
            vc.resumeColumnAutosave()
            if sidebarWasVisible { vc.showSidebar("") } else { vc.hideSidebar("") }
            if listWasVisible { vc.showNoteList("") } else { vc.hideNoteList("") }
        }
        vc.showSidebar("")
        XCTAssertEqual(vc.sidebarSplitView.autosaveName, ViewController.sidebarSplitAutosaveName)
        XCTAssertEqual(vc.splitView.autosaveName, ViewController.noteListSplitAutosaveName)

        vc.savePresentationLayout()
        XCTAssertTrue(vc.sidebarSplitView.autosaveName?.isEmpty ?? true, "the sidebar split still autosaves inside a presentation")
        XCTAssertTrue(vc.splitView.autosaveName?.isEmpty ?? true, "the note list split still autosaves inside a presentation")

        vc.restorePresentationLayout()
        XCTAssertEqual(vc.sidebarSplitView.autosaveName, ViewController.sidebarSplitAutosaveName)
        XCTAssertEqual(vc.splitView.autosaveName, ViewController.noteListSplitAutosaveName)
        XCTAssertTrue(vc.isSidebarVisible)
        XCTAssertTrue(vc.isNotelistVisible)
    }

    /// A presentation started on top of one (a PPT started inside it, or
    /// Settings changing the presentation size by leaving and entering again)
    /// captured the layout a second time, with the columns already collapsed,
    /// so the restore no longer reopened them itself; only the split views
    /// re-reading their autosave brought them back.
    @MainActor
    func testASecondPresentationOnTopKeepsTheFirstOnesColumns() throws {
        forgetSavedColumns()
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let sidebarWasVisible = vc.isSidebarVisible
        let listWasVisible = vc.isNotelistVisible
        let wasSidebar = vc.presentationRestoresSidebar
        let wasList = vc.presentationRestoresNoteList
        defer {
            vc.resumeColumnAutosave()
            vc.presentationRestoresSidebar = wasSidebar
            vc.presentationRestoresNoteList = wasList
            if sidebarWasVisible { vc.showSidebar("") } else { vc.hideSidebar("") }
            if listWasVisible { vc.showNoteList("") } else { vc.hideNoteList("") }
        }
        vc.showNoteList("")
        vc.showSidebar("")
        XCTAssertTrue(vc.isSidebarVisible)
        XCTAssertTrue(vc.isNotelistVisible)
        XCTAssertFalse(vc.isPresentationLayoutSaved)

        vc.savePresentationLayout()
        vc.hideNoteList("")
        XCTAssertFalse(vc.isNotelistVisible)
        XCTAssertFalse(vc.isSidebarVisible)
        XCTAssertTrue(vc.isPresentationLayoutSaved)

        vc.savePresentationLayout()
        XCTAssertTrue(vc.presentationRestoresSidebar, "the second capture recorded the collapsed sidebar")
        XCTAssertTrue(vc.presentationRestoresNoteList, "the second capture recorded the collapsed note list")

        vc.restorePresentationLayout()
        XCTAssertFalse(vc.isPresentationLayoutSaved)
        XCTAssertEqual(vc.sidebarSplitView.autosaveName, ViewController.sidebarSplitAutosaveName)
        XCTAssertTrue(vc.isSidebarVisible)
        XCTAssertTrue(vc.isNotelistVisible)
    }

    /// The storyboard's Preview and Presentation cells drew their image by
    /// state and ignored contentTintColor, so the eye stayed grey in preview
    /// however it was entered. Drawn, a lit button must differ from an unlit one.
    @MainActor
    func testTheModeButtonsDrawTheirAccent() throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        defer { vc.updateToolbarButtonTints() }
        for button in [vc.previewButton, vc.presentationButton].compactMap({ $0 }) {
            func drawn(active: Bool) throws -> Data {
                vc.applyToolbarButtonState(button, isActive: active, activeTint: Theme.accentColor, inactiveTint: Theme.inactiveIconColor)
                let rep = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in: button.bounds))
                button.cacheDisplay(in: button.bounds, to: rep)
                return try XCTUnwrap(rep.tiffRepresentation)
            }
            XCTAssertNotEqual(try drawn(active: true), try drawn(active: false), button.toolTip ?? "")
        }
    }

    /// One mode lit at a time: a preview opened from split
    /// lit the split button and left the eye looking off.
    @MainActor
    func testAPreviewFromSplitLightsOnlyTheEye() throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let wasPreview = vc.sessionPreviewMode
        let wasSplit = vc.sessionSplitMode
        defer {
            vc.sessionPreviewMode = wasPreview
            vc.sessionSplitMode = wasSplit
            vc.updateToolbarButtonTints()
        }
        vc.sessionSplitMode = true
        vc.sessionPreviewMode = true
        vc.updateToolbarButtonTints()
        XCTAssertEqual(vc.previewButton.contentTintColor, Theme.accentColor)
        XCTAssertEqual(vc.toggleSplitButton?.contentTintColor, Theme.inactiveIconColor)
        vc.sessionPreviewMode = false
        vc.updateToolbarButtonTints()
        XCTAssertEqual(vc.toggleSplitButton?.contentTintColor, Theme.accentColor)
    }

    /// Command-4 from the editor left the title editable over the slides.
    @MainActor
    func testThePresentationTitleCannotBeEdited() throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let wasFullScreen = vc.sessionFullScreenMode
        let wasExporting = vc.sessionIsExportingPPT
        let sidebarWasVisible = vc.isSidebarVisible
        let listWasVisible = vc.isNotelistVisible
        defer {
            vc.sessionFullScreenMode = wasFullScreen
            vc.sessionIsExportingPPT = wasExporting
            vc.resumeColumnAutosave()
            if sidebarWasVisible { vc.showSidebar("") } else { vc.hideSidebar("") }
            if listWasVisible { vc.showNoteList("") } else { vc.hideNoteList("") }
        }
        XCTAssertFalse(vc.sessionPresentationMode)
        let position = (UserDefaultsManagement.centersText, UserDefaultsManagement.previewWidth)
        defer { (UserDefaultsManagement.centersText, UserDefaultsManagement.previewWidth) = position }
        UserDefaultsManagement.previewWidth = "100px"
        @MainActor func titleStart(centred: Bool) -> CGFloat {
            UserDefaultsManagement.centersText = centred
            vc.checkTitlebarTopConstraint()
            let leading = vc.titleLabel.superview?.constraints.first { $0.firstItem === vc.titleLabel && $0.firstAttribute == .leading }
            return leading?.constant ?? 0
        }
        XCTAssertGreaterThan(titleStart(centred: true), titleStart(centred: false), "a centred title moves with the text")
        // Marked full screen so the test host's window is not moved into it,
        // and exporting so no toast is queued.
        vc.sessionFullScreenMode = true
        vc.sessionIsExportingPPT = true
        vc.titleLabel.isEditable = true
        vc.enablePresentation()
        XCTAssertTrue(vc.sessionPresentationMode)
        XCTAssertFalse(vc.titleLabel.isEditable, "the title stayed editable in a presentation")
        // A presentation's text stays at the left edge, and so does its title.
        XCTAssertEqual(titleStart(centred: true), titleStart(centred: false), "the title moved off the slides' text")

        vc.sessionFullScreenMode = false
        vc.disablePresentation()
        // With a page loaded, leaving waits for its scroll position from
        // JavaScript before it gives the title back.
        let deadline = Date().addingTimeInterval(3)
        while !vc.titleLabel.isEditable, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(vc.sessionPresentationMode)
        XCTAssertTrue(vc.titleLabel.isEditable, "leaving the presentation did not give the title back")
    }

    @MainActor
    private func isHighlighted(_ editor: EditTextView, at index: Int) -> Bool {
        editor.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: index, effectiveRange: nil) != nil
    }

    /// The matches are searched again on the edit itself. A delayed refresh
    /// (tried 2026-11-11) left Find Next and Replace working on positions from
    /// before the edit, past the end of the text after a deletion.
    @MainActor
    func testAnEditRefreshesTheMatchesAtOnce() {
        let (editor, container) = makeSearchEditor("iphone x")
        editor.showSearchBar(prefilledText: "iphone")
        XCTAssertTrue(isHighlighted(editor, at: 0))
        editor.insertText(" iphone", replacementRange: NSRange(location: 8, length: 0))
        XCTAssertTrue(isHighlighted(editor, at: 9), "the edit refreshes the search")
        editor.insertText("", replacementRange: NSRange(location: 8, length: 7))
        editor.findNext()
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 6), "the only match left")
        withExtendedLifetime(container) {}
    }

    /// The highlights follow the text through an edit while the stored match
    /// ranges do not, so clearing only those ranges left part of a broken
    /// match highlighted.
    @MainActor
    func testAnEditInsideAMatchLeavesNoHighlightBehind() {
        let (editor, container) = makeSearchEditor("aa iphone bb")
        editor.showSearchBar(prefilledText: "iphone")
        editor.insertText("x", replacementRange: NSRange(location: 6, length: 0))
        XCTAssertEqual(editor.string, "aa iphxone bb")
        for index in 0..<(editor.string as NSString).length {
            XCTAssertFalse(isHighlighted(editor, at: index), "highlight left at \(index)")
        }
        withExtendedLifetime(container) {}
    }

    /// A list search opens a note at its first match: the caret goes there
    /// (typing landed at the old caret off screen) and the answer says
    /// whether the body had one.
    @MainActor
    func testASearchOpensTheNoteAtItsFirstMatch() {
        let (editor, container) = makeSearchEditor(String(repeating: "filler line\n", count: 400) + "the Zebra here\n")
        XCTAssertTrue(editor.scrollToFirstSearchMatchIfNeeded(search: "  zebra "))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: (editor.string as NSString).range(of: "Zebra").location, length: 0))
        XCTAssertFalse(editor.scrollToFirstSearchMatchIfNeeded(search: "absent"))
        XCTAssertFalse(editor.scrollToFirstSearchMatchIfNeeded(search: "  "))
        withExtendedLifetime(container) {}
    }

    /// A second export started while one runs is refused, and reset the
    /// running one's preview restore first, so the editor stayed in preview.
    @MainActor
    func testASecondExportLeavesTheRunningOneAlone() throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let wasExporting = vc.sessionIsExporting
        let wasRestoring = vc.shouldRestorePreviewAfterExport
        let wasPreview = UserDefaultsManagement.preview
        defer {
            vc.sessionIsExporting = wasExporting
            vc.shouldRestorePreviewAfterExport = wasRestoring
            UserDefaultsManagement.preview = wasPreview
        }
        // The first export switched the preview on and will switch it off.
        UserDefaultsManagement.preview = true
        vc.sessionIsExporting = true
        vc.shouldRestorePreviewAfterExport = true

        vc.exportFile(type: "Image")
        XCTAssertTrue(vc.shouldRestorePreviewAfterExport)
        XCTAssertTrue(vc.sessionIsExporting)
    }

    /// The note list's own menu trashes its note without the main window
    /// being key; Command-Delete typed elsewhere does not.
    @MainActor
    func testTheListMenuTrashesWithoutTheKeyWindow() {
        let list = NSMenu()
        let move = NSMenuItem(title: "Move", action: nil, keyEquivalent: "")
        list.addItem(move)
        let submenu = NSMenu()
        list.setSubmenu(submenu, for: move)
        let trash = submenu.addItem(withTitle: "Trash", action: nil, keyEquivalent: "")
        let fileMenu = NSMenu()
        let other = fileMenu.addItem(withTitle: "Move to Trash", action: nil, keyEquivalent: "")

        XCTAssertTrue(ViewController.isClickInListMenu(trash, listMenu: list, event: .rightMouseUp))
        XCTAssertTrue(ViewController.isClickInListMenu(move, listMenu: list, event: .leftMouseUp))
        XCTAssertFalse(ViewController.isClickInListMenu(trash, listMenu: list, event: .keyDown), "a key equivalent")
        XCTAssertFalse(ViewController.isClickInListMenu(other, listMenu: list, event: .leftMouseUp), "the File menu")
        XCTAssertFalse(ViewController.isClickInListMenu("", listMenu: list, event: .leftMouseUp))
    }

    /// Alfred and Shortcuts form-encode a space as `+` for a new note's
    /// title or a search; a goto keeps its `+`, so `[[C++]]` still opens C++.
    @MainActor
    func testAPlusIsASpaceOnlyInATitleOrAQuery() throws {
        let new = AppDelegate.routedMiaoYanURL(try XCTUnwrap(URL(string: "miaoyan://new?title=Hello+World")))
        XCTAssertEqual(URLComponents(url: new, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "Hello World")
        let find = AppDelegate.routedMiaoYanURL(try XCTUnwrap(URL(string: "miaoyan://find/foo+bar")))
        XCTAssertEqual(find.lastPathComponent, "foo bar")
        let goto = AppDelegate.routedMiaoYanURL(try XCTUnwrap(URL(string: "miaoyan://goto/C++")))
        XCTAssertEqual(goto.path, "/C++")
    }

    /// Any page can send `miaoyan://attachment`, so a script or an app in
    /// `files/` is shown in Finder instead of started; a document opens.
    @MainActor
    func testAnAttachmentThatRunsCodeIsNotStarted() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanAttach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("run.command")
        try "#!/bin/sh\necho hi\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let app = folder.appendingPathComponent("Tool.app/Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let pdf = folder.appendingPathComponent("report.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)

        XCTAssertFalse(AppDelegate.attachmentOpensDirectly(script))
        XCTAssertFalse(AppDelegate.attachmentOpensDirectly(folder.appendingPathComponent("Tool.app")))
        XCTAssertTrue(AppDelegate.attachmentOpensDirectly(pdf))
    }

    /// Files that carry a command, install something or point elsewhere are
    /// not executable and are not scripts to the system, so the list is of
    /// what opens; documents and media stay one click away.
    @MainActor
    func testOnlyDocumentsAndMediaOpenFromANote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanAttach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func opens(_ name: String) throws -> Bool {
            let file = folder.appendingPathComponent(name)
            try Data("x".utf8).write(to: file)
            return AppDelegate.attachmentOpensDirectly(file)
        }
        let shown = [
            "a.terminal", "a.inetloc", "a.fileloc", "a.webloc", "a.pkg", "a.mpkg", "a.dmg", "a.mobileconfig", "a.workflow", "a.shortcut",
            "a.sh", "a.py", "a.jar", "a.scpt", "a.applescript", "a.plist", "a.TERMINAL", "a.unknownkind", "noextension",
        ]
        for name in shown { XCTAssertFalse(try opens(name), name) }
        let opened = [
            "a.pdf", "a.png", "a.jpg", "a.svg", "a.mov", "a.mp4", "a.mp3", "a.m4a", "a.txt", "a.md", "a.csv", "a.json", "a.html", "a.docx",
            "a.xlsx", "a.pptx", "a.pages", "a.key", "a.numbers", "a.epub", "a.zip", "a.rtf", "a.eml", "a.srt", "a.tex", "a.ipynb",
        ]
        for name in opened { XCTAssertTrue(try opens(name), name) }
        XCTAssertTrue(AppDelegate.attachmentOpensDirectly(folder), "a linked folder opens in Finder")

        let link = folder.appendingPathComponent("link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("a.terminal"))
        XCTAssertFalse(AppDelegate.attachmentOpensDirectly(link))
    }

    @MainActor
    private func keepingTextPosition(_ body: @MainActor () throws -> Void) rethrows {
        let previous = ["previewWidth", "centersText"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in previous {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        try body()
    }

    /// Unless its text is centred, the editor uses the full pane width with
    /// the standard margin so wide windows never hit an invisible mid-pane
    /// wrap wall; Preview Width governs the preview alone.
    @MainActor
    func testEditorStaysFullWidthRegardlessOfPreviewWidth() throws {
        try keepingTextPosition {
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 1400, height: 600))
            editor.configureOnLoad()
            let margin = CGFloat(UserDefaultsManagement.marginSize)

            UserDefaultsManagement.centersText = false
            UserDefaultsManagement.previewWidth = "1000px"
            editor.updateTextContainerInset()
            XCTAssertEqual(editor.textContainerInset.width, margin, accuracy: 0.5)
            XCTAssertEqual(editor.textContainer?.widthTracksTextView, true)
            XCTAssertEqual(try XCTUnwrap(editor.textContainer?.containerSize.width), 1400 - margin * 2, accuracy: 0.5)
        }
    }

    /// Centred text keeps the preview's column in the editor with the room
    /// shared by both sides, and goes back to the full pane where there is
    /// none to share: a narrow window, Full Width, or split mode.
    @MainActor
    func testCentredTextTakesThePreviewsColumnInTheEditor() throws {
        try keepingTextPosition {
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 1400, height: 600))
            editor.configureOnLoad()
            let margin = CGFloat(UserDefaultsManagement.marginSize)
            @MainActor func column() -> (inset: CGFloat, width: CGFloat) {
                editor.updateTextContainerInset()
                return (editor.textContainerInset.width, editor.textContainer?.containerSize.width ?? 0)
            }

            UserDefaultsManagement.centersText = true
            UserDefaultsManagement.previewWidth = "1000px"
            XCTAssertEqual(column().inset, 200 + margin, accuracy: 0.5)
            XCTAssertEqual(column().width, 1000 - margin * 2, accuracy: 0.5)

            editor.isBesidePreview = true
            XCTAssertEqual(column().inset, margin, accuracy: 0.5)
            editor.isBesidePreview = false
            XCTAssertEqual(column().inset, 200 + margin, accuracy: 0.5)

            UserDefaultsManagement.previewWidth = UserDefaultsManagement.FullWidthValue
            XCTAssertEqual(column().inset, margin, accuracy: 0.5)

            UserDefaultsManagement.previewWidth = "1000px"
            editor.setFrameSize(NSSize(width: 800, height: 600))
            XCTAssertEqual(column().inset, margin, accuracy: 0.5)
            XCTAssertEqual(column().width, 800 - margin * 2, accuracy: 0.5)
        }
    }

    /// Runs the update again as soon as the inset is cleared, as the view's
    /// own frame change does when clearing it makes the view shorter.
    private final class ShrinkingEditor: EditTextView {
        private var isNested = false
        override var textContainerInset: NSSize {
            didSet {
                guard !isNested, textContainerInset.height < oldValue.height else { return }
                isNested = true
                updateTextContainerInset()
                isNested = false
            }
        }
    }

    /// The padding was added to what the nested update had already set, so a
    /// note a little taller than its pane stood 104pt under the header.
    @MainActor
    func testTheTopPaddingIsCountedOnceWhenTheViewShrinksMeanwhile() {
        let editor = ShrinkingEditor(frame: NSRect(x: 0, y: 0, width: 1400, height: 600))
        editor.configureOnLoad()
        editor.updateTextContainerInset()
        let expected = editor.textContainerInset.height
        editor.updateTextContainerInset()
        XCTAssertEqual(editor.textContainerInset.height, expected)
    }

    /// Where scroll bars always show the text view is narrower than its pane,
    /// and the text stood left of the title, which is placed on the pane.
    @MainActor
    func testCentredTextIsMeasuredOnThePaneNotTheTextView() throws {
        try keepingTextPosition {
            UserDefaultsManagement.centersText = true
            UserDefaultsManagement.previewWidth = "1000px"
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1400, height: 600))
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 1385, height: 600))
            editor.autoresizingMask = []
            scroll.documentView = editor
            editor.configureOnLoad()
            editor.setFrameSize(NSSize(width: 1385, height: 600))
            editor.updateTextContainerInset()
            XCTAssertEqual(editor.textContainerInset.width, 200 + CGFloat(UserDefaultsManagement.marginSize), accuracy: 0.5)
        }
    }

    /// The preview centres its column on the window, scroll bar included, so
    /// a long note starts where the editor and the title do; never beside the
    /// editor, in a PNG, or in what Word reads from the same style.
    @MainActor
    func testCentredTextIsCentredInThePreviewButNotInSplitExportsOrWord() async throws {
        let previous = (UserDefaultsManagement.centersText, UserDefaultsManagement.previewWidth)
        defer { (UserDefaultsManagement.centersText, UserDefaultsManagement.previewWidth) = previous }
        UserDefaultsManagement.previewWidth = "1000px"
        UserDefaultsManagement.centersText = false
        let left = HtmlManager.previewStyle()
        XCTAssertEqual(MPreviewView.exportLayoutCSS(adjustLayout: false), "")
        UserDefaultsManagement.centersText = true
        XCTAssertTrue(HtmlManager.previewStyle().hasPrefix(left))
        XCTAssertEqual(HtmlManager.previewStyle(notePage: true), left)

        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1400, height: 600))
        web.loadHTMLString(
            """
            <html class="thin-scrollers"><head><style>html::-webkit-scrollbar { width: 11px } body { margin: 0 }
            #write { box-sizing: border-box } \(HtmlManager.previewStyle())</style></head>
            <body><div id="write"><div style="height: 5000px">text</div></div></body></html>
            """, baseURL: nil)
        for _ in 0..<250 {
            if (try? await web.evaluateJavaScript("document.readyState === 'complete' && !!document.getElementById('write')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        func start(after script: String = "") async throws -> Double {
            let value = try await web.evaluateJavaScript("\(script); document.getElementById('write').getBoundingClientRect().left")
            return try XCTUnwrap(value as? Double)
        }
        let scrollBar = try await web.evaluateJavaScript("window.innerWidth - document.documentElement.clientWidth") as? Double
        XCTAssertEqual(scrollBar, 11, "the page must have a scroll bar that takes room")
        let centred = try await start()
        XCTAssertEqual(centred, 200, accuracy: 0.1)
        let split = try await start(after: "document.documentElement.classList.add('miaoyan-split-mode')")
        XCTAssertEqual(split, 0, accuracy: 0.1)
        let sheet = HtmlManager.jsStringLiteral(MPreviewView.exportLayoutCSS(adjustLayout: false))
        let png = try await start(
            after: "document.documentElement.classList.remove('miaoyan-split-mode'); var s = document.createElement('style'); s.textContent = \(sheet); document.head.append(s)")
        XCTAssertEqual(png, 0, accuracy: 0.1)
    }

    /// External folders/files opened via File > Open are deduplicated, capped,
    /// disambiguated when sharing a folder name, and cleared cleanly.
    @MainActor
    func testRecentSingleLocationsDeduplicateDisambiguateAndClear() {
        let previous = UserDefaults.standard.data(forKey: "recentSingleModeLocations")
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: "recentSingleModeLocations")
            } else {
                UserDefaults.standard.removeObject(forKey: "recentSingleModeLocations")
            }
        }

        UserDefaultsManagement.clearRecentSingleLocations()
        let emptyItems = RecentLocationsMenuFiller.items(for: [], target: nil)
        XCTAssertEqual(emptyItems.count, 1)
        XCTAssertFalse(emptyItems[0].isEnabled)

        let alphaDocs = URL(fileURLWithPath: "/tmp/miaoyan-recent-a/docs")
        let betaDocs = URL(fileURLWithPath: "/tmp/miaoyan-recent-b/docs")
        UserDefaultsManagement.recordRecentSingleLocation(alphaDocs, bookmark: nil)
        UserDefaultsManagement.recordRecentSingleLocation(betaDocs, bookmark: nil)
        UserDefaultsManagement.recordRecentSingleLocation(alphaDocs, bookmark: nil)

        let stored = UserDefaultsManagement.recentSingleLocations
        XCTAssertEqual(stored.map(\.path), [alphaDocs.resolvingSymlinksInPath().path, betaDocs.resolvingSymlinksInPath().path])

        let menuItems = RecentLocationsMenuFiller.items(for: stored, target: nil)
        XCTAssertEqual(menuItems.count, 4)  // 2 locations + separator + Clear Menu
        XCTAssertEqual(menuItems[0].title, "docs (miaoyan-recent-a)")
        XCTAssertEqual(menuItems[1].title, "docs (miaoyan-recent-b)")
        XCTAssertTrue(menuItems[2].isSeparatorItem)
        XCTAssertEqual(menuItems[3].action, #selector(ViewController.clearRecentLocations(_:)))

        UserDefaultsManagement.clearRecentSingleLocations()
        XCTAssertTrue(UserDefaultsManagement.recentSingleLocations.isEmpty)
    }

    @MainActor
    func testExitSingleModeOnTheStandInDoesNotTrap() {
        let standIn = ViewController()
        XCTAssertNil(standIn.storageOutlineView)
        standIn.exitSingleMode()
        XCTAssertNil(standIn.storageOutlineView)
    }

    /// In a split narrower than the bar it ran over the note list.
    @MainActor
    func testTheFindBarStaysInsideANarrowPane() throws {
        for (paneWidth, barWidth) in [(CGFloat(800), CGFloat(360)), (300, 268), (280, 248)] {
            let window = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 400))
            let pane = NSView(frame: NSRect(x: 200, y: 0, width: paneWidth, height: 400))
            window.addSubview(pane)
            let bar = PreviewSearchBar(frame: .zero)
            bar.setMode(.replace)
            window.addSubview(bar)
            NSLayoutConstraint.activate(bar.constraints(in: pane, trailing: 24) + [bar.heightAnchor.constraint(equalToConstant: 76)])
            window.layoutSubtreeIfNeeded()
            XCTAssertEqual(bar.frame.width, barWidth, accuracy: 0.5)
            XCTAssertEqual(bar.frame.maxX, pane.frame.maxX - 24, accuracy: 0.5)
            let shown = bar.subviews.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
            for view in shown { XCTAssertTrue(bar.bounds.contains(view.frame), "\(view) leaves the bar at \(paneWidth)") }
            for (index, view) in shown.enumerated() {
                for other in shown[(index + 1)...] {
                    XCTAssertFalse(view.frame.insetBy(dx: 0.5, dy: 0.5).intersects(other.frame), "\(view) covers \(other) at \(paneWidth)")
                }
            }
        }
    }
}
