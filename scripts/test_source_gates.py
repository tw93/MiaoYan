"""Source gates for fixes that live in AppKit wiring no unit test can drive: each reads the Swift file that held a
user-reported defect and fails on the shape that shipped it (docs/incidents.md names the rows).

    python3 -m unittest discover -s scripts -p 'test_*.py'

Each gate matches the code's syntax (a whole statement or a function body), never a bare identifier, so a comment
that mentions the fix cannot satisfy it.
"""

import json
import os
import plistlib
import re
import shutil
import subprocess
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def source(path):
    return (ROOT / path).read_text("utf-8")


def block_after(text, start):
    """The text between the first `{` at or after `start` and its matching `}`, braces in comments skipped."""
    open_at = text.index("{", start)
    depth = 0
    i = open_at
    while i < len(text):
        if text.startswith("//", i):
            i = text.index("\n", i)
            continue
        if text.startswith("/*", i):
            i = text.index("*/", i) + 2
            continue
        char = text[i]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return text[open_at + 1 : i]
        i += 1
    raise ValueError("unbalanced braces")


def function_body(text, signature):
    at = text.find(signature)
    if at < 0:
        raise AssertionError(f"{signature} not found")
    return block_after(text, at)


def code_lines(body):
    return [line.split("//", 1)[0].strip() for line in body.splitlines() if line.split("//", 1)[0].strip()]


class KeyMonitorGateTests(unittest.TestCase):
    def test_the_editor_key_monitor_passes_every_key_on_but_return_from_the_list(self):
        """#491: the window's local keyDown monitor returned nil for every key its handler claimed, which swallowed
        Command-C system-wide on macOS Tahoe. The monitor ends by returning the event, and its one `return nil` sits
        in an `if` that names kVK_Return (Return from the list or sidebar has already moved focus)."""
        text = source("Controllers/ViewController.swift")
        monitor = re.search(r"NSEvent\.addLocalMonitorForEvents\(matching: NSEvent\.EventTypeMask\.keyDown\)", text)
        self.assertIsNotNone(monitor, "the editor's keyDown monitor moved; update this gate with it")
        lines = code_lines(block_after(text, monitor.end()))
        self.assertRegex(lines[-1], r"^return (event|\$0)$", "the monitor must end by passing the event on")
        for index, line in enumerate(lines):
            if re.search(r"\breturn nil\b", line):
                guard = next((lines[j] for j in range(index - 1, -1, -1) if lines[j].startswith("if ")), "")
                self.assertTrue(
                    guard.endswith("{") and "kVK_Return" in guard and "return nil" not in guard,
                    f"`return nil` outside an `if ... kVK_Return ... {{` block: {line!r} after {guard!r}",
                )


class PreviewFrameGateTests(unittest.TestCase):
    def test_the_preview_is_sized_against_the_preview_pane_first(self):
        """#541: refreshEditArea sized the markdown view against editAreaScroll, which preview-only mode collapses to
        zero width, so reopening a closed window showed a blank preview. Every frame taken from editAreaScroll's
        bounds is the fallback after previewScrollView."""
        sites = []
        for path in ("Controllers/MainWindowController.swift", "Controllers/ViewController+Editor.swift",
                     "Views/EditTextView.swift"):
            for line in source(path).splitlines():
                code = line.split("//", 1)[0]
                if re.search(r"editAreaScroll\)?\.bounds", code):
                    sites.append((path, code.strip()))
        self.assertIn("Controllers/MainWindowController.swift", {path for path, _ in sites})
        for path, code in sites:
            self.assertRegex(code, r"previewScrollView.*?\?\?\s*[\w?.]*editAreaScroll", f"{path}: {code}")
        refresh = function_body(source("Controllers/MainWindowController.swift"), "func refreshEditArea(")
        self.assertRegex(refresh, r"let newFrame = \(vc\.previewScrollView \?\? vc\.editAreaScroll\)\.bounds")


class PreviewRoundTripGateTests(unittest.TestCase):
    def test_leaving_preview_scrolls_back_to_the_line_after_the_refill(self):
        """Every Command-3 round trip left the editor about a third higher (paragraph 50, 33, 23, 15; 2026-11-22,
        in 4.11.0): disablePreview scaled the ratio saved on entry by the editor's height before refillEditArea's
        queued fill, a layout estimate (11402 pt for a 16762 pt note). Entry keeps the top line, and the exit scrolls
        to it in a block queued after the refill, the ratio only a fallback."""
        text = source("Controllers/ViewController+Editor.swift")
        enable = code_lines(function_body(text, "func enablePreview()"))
        self.assertIn("savedEditorTopPlace = editorTopPlace()", enable)
        disable = function_body(text, "func disablePreview()")
        refill = disable.find("self.refillEditArea(suppressSave: true)")
        place = disable.find("if shouldUseStoredState, let place = storedTopPlace {")
        self.assertGreater(refill, 0, "the refill moved; update this gate with it")
        self.assertGreater(place, refill, "the line is restored after the refill is queued")
        queued = code_lines(block_after(disable, disable.index("DispatchQueue.main.async", place)))
        self.assertEqual(queued, ["[weak self] in", "self?.scrollEditor(toTopPlace: place)"])
        self.assertRegex(disable[place:], r"(?s)^if shouldUseStoredState, let place = storedTopPlace \{.*?\} else \{\s*self\.scrollEditor\(toRatio: ratioToRestore\)")

class PreviewShowsTheNoteGateTests(unittest.TestCase):
    def test_scrolls_to_the_editor_wait_for_the_page_to_show_the_note(self):
        """The first Command-3 on a long note showed its top, and the split pane went back to the top after a round
        trip through preview (2026-11-22, in 4.11.0): enablePreview's scroll ran on a page that was ready but still
        held the preloaded blank note, and enableSplitViewMode never synced again because the scroll observer from
        before preview was still there. Both wait for the page to show the editor's note."""
        text = source("Controllers/ViewController+Editor.swift")
        enable = function_body(text, "func enablePreview()")
        at = enable.find("self?.editArea.markdownView?.scrollToLine(editorVisibleLine")
        self.assertGreater(at, 0, "the scroll moved; update this gate with it")
        self.assertRegex(enable[:at], r"editArea\.markdownView\?\.runWhenShowing\(note\) \{ \[weak self\] in\s*\Z")
        split = function_body(text, "private func enableSplitViewMode()")
        self.assertRegex(split, r"startSplitScrollSync\(\)[\s\S]*?editArea\.markdownView\?\.runWhenShowing\(note\) \{ \[weak self\] in\s*self\?\.syncPreviewToEditor\(\)")
        sync = code_lines(function_body(text, "func syncPreviewToEditor()"))
        self.assertIn("lastSyncedEditorOffset = -1", sync)

class SingleModeGateTests(unittest.TestCase):
    def test_single_mode_is_cleared_before_launch_loads_the_library_and_on_quit(self):
        """#503: opening one .md file stored single mode in UserDefaults, and a Command-Q or crash kept it, so the next
        launch loaded only that file's folder and the library's notes and folders seemed gone. Launch clears it
        before Storage loads projects, and terminate clears it again."""
        text = source("Controllers/AppDelegate.swift")
        clear = "UserDefaultsManagement.clearSingleMode()"
        launch = code_lines(function_body(text, "func applicationWillFinishLaunching("))
        self.assertIn(clear, launch)
        loads = [i for i, line in enumerate(launch) if re.search(r"\bstorage\.load(Projects|Documents)\(", line)]
        self.assertTrue(loads, "launch no longer loads the library here; move this gate with it")
        self.assertLess(launch.index(clear), loads[0])
        self.assertIn(clear, code_lines(function_body(text, "func applicationWillTerminate(")))



class MarkupFontGateTests(unittest.TestCase):
    def test_markup_brackets_use_the_english_system_face(self):
        # #580: under a Simplified Chinese interface the plain system face hands `[` and `]` to
        # .CJKSymbolsFallbackSC and the editor drew a link's brackets as nothing. A test process runs in
        # English and cannot switch the face's language, so the shape is gated here.
        body = code_lines(function_body(source("Helpers/NotesTextProcessor.swift"), "public static var markupFont: NSFont"))
        self.assertTrue(any('CTFontCreateUIFontForLanguage(.system, size, "en" as CFString)' in line for line in body), body)
        self.assertFalse(any(line.startswith("NSFont.systemFont(") for line in body), body)


class CountedStringLocaleGateTests(unittest.TestCase):
    def test_counted_strings_format_with_the_bundles_locale(self):
        """I-76: `String.localizedStringWithFormat` picks the plural form by `Locale.current`, so on a Mac running in
        Chinese, which has no singular in CLDR, the English interface read "1 notes". `testCountedStringsTakeSingularAndPlural`
        reads `Locale.current` from the host, which is English here and in CI, so it passes on the old code there; this
        gate holds the fix wherever it runs."""
        body = code_lines(function_body(source("Helpers/Localization.swift"), "static func count(_ key: String, _ n: Int) -> String"))
        self.assertIn(
            "let locale = bundle.preferredLocalizations.first.map(Locale.init(identifier:)) ?? .current", body)
        self.assertIn("return String(format: str(key), locale: locale, n)", body)
        for path in sorted(ROOT.rglob("*.swift")):
            if any(part in {".build", "build", "DerivedData", "Pods"} for part in path.relative_to(ROOT).parts):
                continue
            text = path.read_text("utf-8", errors="replace")
            self.assertNotIn("localizedStringWithFormat(", text, f"{path.relative_to(ROOT)} formats by the host's locale")


class PieColorGateTests(unittest.TestCase):
    def test_pie_slices_are_eight_colours_apart_from_the_panel(self):
        """Mermaid took pie1..3 from primary, secondary and tertiary, which are the paper and its panel, so slices 1
        and 3 matched each other and the page (2026-11-22). theme-config.js now sets eight slice colours per theme."""
        node = shutil.which("node")
        if node is None:
            # A skip here lets CI pass without checking anything.
            if os.environ.get("CI"):
                self.fail("node is missing on CI, so the pie colour gate cannot run")
            self.skipTest("node is needed to resolve theme-config.js")
        program = (
            "global.window = {};"
            "eval(require('fs').readFileSync(process.argv[1], 'utf8'));"
            "const out = {};"
            "for (const k of ['light', 'dark']) out[k] = window.ThemeColors.getMermaidConfig(k === 'dark').themeVariables;"
            "console.log(JSON.stringify(out));"
        )
        themes = json.loads(subprocess.run(
            [node, "-e", program, str(ROOT / "Resources/DownView.bundle/js/theme-config.js")],
            check=True, capture_output=True, text=True).stdout)
        for name, v in themes.items():
            slices = [v[f"pie{i}"].upper() for i in range(1, 9)]
            self.assertEqual(len(set(slices)), 8, f"{name}: {slices}")
            self.assertNotIn(v["background"].upper(), slices, name)
            self.assertNotIn(v["primaryColor"].upper(), slices, name)
            self.assertEqual(v["pieOpacity"], "1", name)
            # A pie is a ring: the last slice touches the first. With any count
            # up to twelve, no two touching slices share a colour, and the green
            # and the teal never touch (2026-11-22: seven slices put them
            # together, nine repeated slice 1).
            clash = {"light": {"#93B099", "#97C1BA"}, "dark": {"#407E68", "#4EB592"}}[name]
            ring = [v[f"pie{i}"].upper() for i in range(1, 13)]
            for count in range(2, 13):
                for i in range(count):
                    a, b = ring[i], ring[(i + 1) % count]
                    self.assertNotEqual(a, b, f"{name}: {count} slices, {i + 1} and {(i + 1) % count + 1}")
                    self.assertNotEqual({a, b}, clash, f"{name}: {count} slices put the green beside the teal")


PROD_SWIFT_DIRS = ("Business", "Controllers", "Extensions", "Helpers", "Views")


def prod_swift_files(include_core=False):
    dirs = list(PROD_SWIFT_DIRS) + (["Packages/MiaoYanCore/Sources"] if include_core else [])
    for folder in dirs:
        base = ROOT / folder
        if base.is_dir():
            yield from sorted(base.rglob("*.swift"))


def strip_swift_comments(text):
    """Strip // and /* */ comments while preserving string literals intact."""
    out = []
    i, n = 0, len(text)
    while i < n:
        if text.startswith('"""', i):
            end = text.find('"""', i + 3)
            end = n if end < 0 else end + 3
            out.append(text[i:end])
            i = end
        elif text[i] == '"':
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                elif text[j] == '"':
                    j += 1
                    break
                else:
                    j += 1
            out.append(text[i:j])
            i = j
        elif text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end < 0 else end + 2
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def strings_table(path):
    text = strip_swift_comments(path.read_text("utf-8"))
    return {
        unescape_strings_literal(key): unescape_strings_literal(value)
        for key, value in re.findall(r'"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;', text)
    }


def parse_strings_file(path):
    return set(strings_table(path))


def format_specifiers(text):
    """The specifiers in argument order: `%2$@ %1$d` is `[d, @]`."""
    found = re.findall(r"%(?:(\d+)\$)?([@dfsu]|l+[du])", text.replace("%%", ""))
    return [kind for _, kind in sorted((int(place or index), kind) for index, (place, kind) in enumerate(found, 1))]


def unescape_strings_literal(raw):
    raw = re.sub(r"\\U([0-9A-Fa-f]{4,8})", lambda m: chr(int(m.group(1), 16)), raw)
    raw = re.sub(r"\\u\{([0-9A-Fa-f]{1,8})\}", lambda m: chr(int(m.group(1), 16)), raw)
    return (
        raw.replace('\\"', '"')
        .replace("\\n", "\n")
        .replace("\\r", "\r")
        .replace("\\t", "\t")
        .replace("\\\\", "\\")
    )


class PreviewAndBundleContractGateTests(unittest.TestCase):
    def test_preview_and_ppt_bundle_contracts_and_offline_assets(self):
        """I-14, I-30, I-97, I-100, I-107, I-120, I-141, I-155: DownView.bundle HTML/CSS/JS stays 100% offline with
        existing local assets, every global JS namespace member referenced by HTML/JS/Swift exists, Swift never
        interpolates into JS backtick literals, and ordinary items inside task lists keep their bullets (`cb-plain`)."""
        bundle = ROOT / "Resources/DownView.bundle"
        for html_path in sorted(bundle.glob("*.html")):
            html = html_path.read_text("utf-8")
            for attr, ref in re.findall(r'<(?:script|link)\b[^>]*?\b(src|href)=["\']([^"\']+)["\']', html, re.I):
                if ref.startswith(("data:", "#")):
                    continue
                self.assertFalse(
                    ref.startswith(("http://", "https://", "//")),
                    f"{html_path.name} loads remote {attr}={ref!r}",
                )
                clean_ref = ref.split("?", 1)[0].split("#", 1)[0]
                self.assertTrue((bundle / clean_ref).is_file(), f"{html_path.name} references missing {clean_ref!r}")

        for css_path in sorted(bundle.rglob("*.css")):
            css = css_path.read_text("utf-8", errors="replace")
            for block in re.findall(r"@font-face\s*\{[^}]*\}", css, re.S):
                urls = [u.strip(" '\"") for u in re.findall(r"url\(([^)]+)\)", block)]
                for url in urls:
                    self.assertFalse(
                        url.startswith(("http://", "https://", "//")),
                        f"{css_path.relative_to(ROOT)} fetches remote font {url!r}",
                    )
                local_files = [
                    (css_path.parent / u.split("?", 1)[0].split("#", 1)[0]).is_file()
                    for u in urls
                    if not u.startswith("data:")
                ]
                if local_files:
                    self.assertTrue(any(local_files), f"{css_path.relative_to(ROOT)} has @font-face with no existing font file")

        markmap = (bundle / "js/markmap.min.js").read_text("utf-8", errors="replace")
        for forbidden in ("jsdelivr.net", "unpkg.com", "alipayobjects.com"):
            self.assertNotIn(forbidden, markmap, f"markmap.min.js leaked CDN host {forbidden}")

        # I-155 (84e105c4): plain items inside a task list keep their bullet via `cb-plain`.
        common_js = (bundle / "js/common.js").read_text("utf-8")
        typo_css = (bundle / "css/typography.css").read_text("utf-8")
        self.assertIn("classList.add('cb-plain')", common_js)
        self.assertRegex(typo_css, r"\.heti\s+ul\.cb\s*>\s*li\.cb-plain\s*\{[^}]*list-style-type:\s*disc;")

        # I-14: never interpolate Swift values into JS backtick template literals.
        for path in prod_swift_files():
            if path.relative_to(ROOT).as_posix() == "Helpers/TextFormatter.swift":
                continue
            code = strip_swift_comments(path.read_text("utf-8"))
            self.assertNotIn("`\\(", code, f"{path.relative_to(ROOT)} interpolates into a JS backtick template literal")

        # I-120 / I-141: verify every JS namespace member called from HTML, JS, or Swift exists.
        node = shutil.which("node")
        if node is None:
            if os.environ.get("CI"):
                self.fail("node is missing on CI")
            self.skipTest("node is needed to verify JS namespace contracts")
        probe = r"""
        const fs = require('fs'), vm = require('vm'), path = require('path');
        const bundle = process.argv[1];
        const noop = () => ({ addEventListener(){}, removeEventListener(){}, setAttribute(){}, classList:{add(){},remove(){},toggle(){},contains(){return false;}}, style:{}, querySelector(){return null;}, querySelectorAll(){return [];} });
        const ctx = {
          console, setTimeout, clearTimeout, setInterval, clearInterval, URL, Math, Date, JSON, Object, Array, RegExp, Map, Set, Promise,
          matchMedia: () => ({ matches: false, addEventListener(){}, addListener(){} }),
          requestAnimationFrame: () => 0,
          MutationObserver: function(){ this.observe = () => {}; this.disconnect = () => {}; },
          ResizeObserver: function(){ this.observe = () => {}; this.disconnect = () => {}; },
          IntersectionObserver: function(){ this.observe = () => {}; this.disconnect = () => {}; },
          localStorage: { getItem(){return null;}, setItem(){}, removeItem(){} },
          location: { href: 'file:///', hash: '' },
          navigator: { userAgent: '', clipboard: { writeText: async () => {} } },
          webkit: { messageHandlers: {} },
          document: {
            documentElement: noop(), head: noop(), body: noop(),
            getElementById: () => null, querySelector: () => null, querySelectorAll: () => [],
            createElement: () => noop(), addEventListener(){}, createTreeWalker: () => ({ nextNode: () => null })
          }
        };
        ctx.window = ctx; ctx.globalThis = ctx;
        vm.createContext(ctx);
        const names = ['MiaoYanCommon', 'ThemeConfig', 'ThemeColors', 'DiagramHandler', 'MiaoYanTOC'];
        for (const f of ['js/theme-config.js', 'js/common.js', 'js/theme-manager.js', 'js/diagram-handler.js', 'js/app.js']) {
          const src = fs.readFileSync(path.join(bundle, f), 'utf8') + '\n' +
            names.map(n => `if (typeof ${n} !== 'undefined') window.${n} = ${n};`).join('\n');
          try { vm.runInContext(src, ctx, { filename: f }); } catch (_) {}
        }
        const out = {};
        for (const n of names) {
          const obj = ctx[n];
          const props = new Set();
          if (obj) {
            for (let cur = obj; cur && cur !== Object.prototype; cur = Object.getPrototypeOf(cur)) {
              Object.getOwnPropertyNames(cur).forEach(k => props.add(k));
            }
            if (typeof obj === 'function' && obj.prototype) {
              Object.getOwnPropertyNames(obj.prototype).forEach(k => props.add(k));
            }
          }
          out[n] = Array.from(props);
        }
        console.log(JSON.stringify(out));
        """
        exported = {
            k: set(v)
            for k, v in json.loads(
                subprocess.run([node, "-e", probe, str(bundle)], check=True, capture_output=True, text=True).stdout
            ).items()
        }
        for js_file in ("js/theme-config.js", "js/common.js", "js/theme-manager.js", "js/diagram-handler.js", "js/app.js"):
            js_src = (bundle / js_file).read_text("utf-8")
            for ns in exported:
                for inst_prop in re.findall(r"\bthis\.([A-Za-z_]\w*)\s*=", js_src):
                    exported[ns].add(inst_prop)

        call_surfaces = list(bundle.glob("*.html")) + [
            bundle / f for f in ("js/theme-config.js", "js/common.js", "js/theme-manager.js", "js/diagram-handler.js", "js/app.js", "js/index.js")
            if (bundle / f).is_file()
        ] + list(prod_swift_files())
        ns_pattern = re.compile(r"\b(MiaoYanCommon|ThemeConfig|ThemeColors|DiagramHandler|MiaoYanTOC)\.([A-Za-z_]\w*)")
        for surf in call_surfaces:
            raw = surf.read_text("utf-8", errors="replace")
            if surf.suffix == ".swift":
                raw = "\n".join(line.split("//", 1)[0] for line in raw.splitlines())
            for ns, member in ns_pattern.findall(raw):
                if member in {"prototype", "constructor", "bind", "call", "apply"}:
                    continue
                self.assertIn(member, exported[ns], f"{surf.relative_to(ROOT)} calls missing {ns}.{member}")


class LivePreviewAndSandboxConfinementGateTests(unittest.TestCase):
    def test_live_update_steps_match_render_page_and_load_file_url_stays_confined(self):
        """I-22, I-23, I-43, I-64: every post-render step in `MiaoYanCommon.renderPage()` is also wired in
        `renderBlocks(nodes)` for incremental split-view updates, and `loadFileURL` never grants root `/` access."""
        common = source("Resources/DownView.bundle/js/common.js")
        render_page = block_after(common, common.index("renderPage()"))
        render_blocks = block_after(common, common.index("renderBlocks(nodes)"))
        page_steps = set(re.findall(r"\bthis\.([A-Za-z_]\w*)\(", render_page)) - {"initializeCore", "setupScrollCorners"}
        block_steps = set(re.findall(r"\bthis\.([A-Za-z_]\w*)\(", render_blocks))
        self.assertTrue(page_steps, "found no post-render steps in renderPage()")
        self.assertEqual(page_steps - block_steps, set(), f"renderPage() steps missing from renderBlocks(): {sorted(page_steps - block_steps)}")

        for path in prod_swift_files():
            code = strip_swift_comments(path.read_text("utf-8"))
            for match in re.finditer(r"loadFileURL\s*\(", code):
                snippet = code[match.start() : match.start() + 260]
                self.assertNotRegex(
                    snippet,
                    r'allowingReadAccessTo:\s*URL\(fileURLWithPath:\s*"/"\)',
                    f"{path.relative_to(ROOT)} grants root '/' access in loadFileURL",
                )


class EditorBufferOwnershipAndUndoGateTests(unittest.TestCase):
    def test_editor_storage_mutations_preserve_owner_and_undo(self):
        """I-02, I-10, I-21, I-86, I-143: wholesale `setAttributedString` runs only through `EditTextView.publishStorage`
        (plus the read-only licenses sheet), and every `textStorage.replaceCharacters` is bracketed by
        `shouldChangeText` and `didChangeText` so `NSUndoManager` never desyncs."""
        set_attr_sites = []
        for path in prod_swift_files():
            rel = path.relative_to(ROOT).as_posix()
            code = strip_swift_comments(path.read_text("utf-8"))
            for _ in re.finditer(r"textStorage\??\.setAttributedString\s*\(", code):
                set_attr_sites.append(rel)
            for match in re.finditer(r"textStorage\??\.replaceCharacters\s*\(", code):
                before = code[max(0, match.start() - 450) : match.start()]
                after = code[match.end() : match.end() + 350]
                self.assertIn("shouldChangeText(", before, f"{rel} calls replaceCharacters without shouldChangeText")
                self.assertIn("didChangeText()", after, f"{rel} calls replaceCharacters without didChangeText")
            self.assertNotRegex(code, r"\b(?:editArea|textView)\.string\s*=(?!=)", f"{rel} assigns .string directly")

        self.assertEqual(
            sorted(set_attr_sites),
            ["Controllers/OpenSourceLicensesWindowController.swift", "Views/EditTextView.swift"],
        )


class LocalizationSymmetryGateTests(unittest.TestCase):
    def test_localization_tables_variant_groups_and_i18n_keys_stay_in_sync(self):
        """I-76, I-123, I-140: all 7 translated `.lproj` tables and `PBXVariantGroup` entries stay
        symmetric, and every `I18n.str` / `I18n.count` literal resolves in every translated locale with the format
        specifiers of its key; every menu item has a title in each `Main.strings`."""
        pbx = source("MiaoYan.xcodeproj/project.pbxproj")
        for group_name, expected in (
            ("Main.storyboard", {"de", "es", "fr", "ja", "ko", "zh-Hans", "zh-Hant"}),
            ("Localizable.strings", {"de", "es", "fr", "ja", "ko", "zh-Hans", "zh-Hant"}),
            ("InfoPlist.strings", {"de", "es", "fr", "ja", "ko", "zh-Hans", "zh-Hant"}),
            ("Localizable.stringsdict", {"de", "en", "es", "fr"}),
        ):
            m = re.search(
                r"/\*\s*" + re.escape(group_name) + r"\s*\*/\s*=\s*\{\s*isa\s*=\s*PBXVariantGroup;.*?children\s*=\s*\((.*?)\);",
                pbx,
                re.S,
            )
            self.assertIsNotNone(m, f"missing PBXVariantGroup for {group_name}")
            locales = set(re.findall(r"/\*\s*([A-Za-z-]+)\s*\*/", m.group(1)))
            self.assertTrue(expected.issubset(locales), f"{group_name} missing locales: {expected - locales}")

        loc_dir = ROOT / "Resources/Localization"
        translated_locales = ("de", "es", "fr", "ja", "ko", "zh-Hans", "zh-Hant")
        locale_keys = {}
        for loc in translated_locales:
            lproj = loc_dir / f"{loc}.lproj"
            table = strings_table(lproj / "Localizable.strings")
            for key, value in table.items():
                self.assertEqual(format_specifiers(value), format_specifiers(key), f"{loc}: {key!r}")
            keys = set(table)
            sdict = lproj / "Localizable.stringsdict"
            if sdict.is_file():
                keys |= set(plistlib.loads(sdict.read_bytes()).keys())
            locale_keys[loc] = keys - {"%@: %@"}

        baseline = locale_keys["zh-Hans"]
        for loc in translated_locales:
            missing = baseline - locale_keys[loc]
            extra = locale_keys[loc] - baseline
            self.assertEqual((missing, extra), (set(), set()), f"{loc} key drift: missing={missing}, extra={extra}")

        en_dict = set(plistlib.loads((loc_dir / "en.lproj/Localizable.stringsdict").read_bytes()).keys())
        for loc in ("de", "es", "fr"):
            plurals = plistlib.loads((loc_dir / f"{loc}.lproj/Localizable.stringsdict").read_bytes())
            self.assertEqual(en_dict, set(plurals), loc)
            for key, entry in plurals.items():
                for form in ("one", "other"):
                    self.assertEqual(format_specifiers(entry["count"][form]), format_specifiers(key), f"{loc} {form}: {key!r}")

        storyboard = ET.parse(loc_dir / "Base.lproj/Main.storyboard")
        menu_titles = {
            f"{item.attrib['id']}.title"
            for tag in ("menuItem", "menu")
            for item in storyboard.iter(tag)
            if item.get("title") and item.get("isSeparatorItem") != "YES"
        }
        self.assertGreater(len(menu_titles), 100)
        for loc in translated_locales:
            missing = menu_titles - parse_strings_file(loc_dir / f"{loc}.lproj/Main.strings")
            self.assertEqual(missing, set(), f"{loc} menu titles missing: {missing}")

        self.assertLessEqual(
            set(translated_locales) | {"en"}, set(plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleLocalizations"])
        )

        for path in prod_swift_files():
            code = strip_swift_comments(path.read_text("utf-8"))
            for key_raw in re.findall(r'\bI18n\.str\(\s*"((?:\\.|[^"\\])*)"\s*\)', code):
                key = unescape_strings_literal(key_raw)
                self.assertIn(key, baseline, f"{path.relative_to(ROOT)} uses untranslated I18n.str({key!r})")
            for key_raw in re.findall(r'\bI18n\.count\(\s*"((?:\\.|[^"\\])*)"\s*,', code):
                key = unescape_strings_literal(key_raw)
                self.assertIn(key, baseline, f"{path.relative_to(ROOT)} uses untranslated I18n.count({key!r})")
                self.assertIn(key, en_dict, f"{path.relative_to(ROOT)} uses I18n.count({key!r}) missing from en stringsdict")


class MenuParityAndSwiftPunctuationGateTests(unittest.TestCase):
    def test_main_menu_actions_plist_icons_and_fullwidth_escapes(self):
        """I-07, I-13, I-35, I-46, I-87: every `Main.storyboard` menu action is answered in the window, `Info.plist` document icons exist on disk, and production Swift escapes full-width
        ASCII-twin punctuation."""
        tree = ET.parse(ROOT / "Resources/Localization/Base.lproj/Main.storyboard")
        main_menu = tree.find(".//menu[@key='mainMenu']")
        self.assertIsNotNone(main_menu)
        selectors = {
            act.attrib["selector"].rstrip(":")
            for act in main_menu.findall(".//connections/action")
            if "selector" in act.attrib
        }
        system_selectors = {
            "arrangeInFront", "capitalizeWord", "centerSelectionInVisibleArea", "CheckForUpdates",
            "checkSpelling", "clearRecentDocuments", "copy", "cut", "delete", "hide",
            "hideOtherApplications", "lowercaseWord", "orderFrontStandardAboutPanel", "paste",
            "pasteAsPlainText", "performClose", "performFindPanelAction", "performMiniaturize",
            "performZoom", "redo", "selectAll", "showGuessPanel", "showHelp", "startDictation",
            "startSpeaking", "stopSpeaking", "toggleAutomaticDashSubstitution",
            "toggleAutomaticQuoteSubstitution", "toggleAutomaticSpellingCorrection",
            "toggleAutomaticTextReplacement", "toggleContinuousSpellChecking", "toggleFullScreen",
            "toggleGrammarChecking", "toggleSmartInsertDelete", "undo", "unhideAllApplications",
            "uppercaseWord",
        }
        app_selectors = selectors - system_selectors
        window_code = "\n".join(
            strip_swift_comments(p.read_text("utf-8"))
            for folder in ("Controllers", "Views", "Helpers")
            for p in sorted((ROOT / folder).rglob("*.swift"))
        )
        for sel in sorted(app_selectors):
            self.assertRegex(window_code, rf"\bfunc\s+{re.escape(sel)}\s*\(", f"window missing menu action {sel}")

        info = plistlib.loads((ROOT / "Info.plist").read_bytes())
        for doc in info.get("CFBundleDocumentTypes", []):
            icon = doc.get("CFBundleTypeIconFile")
            if icon:
                icon_file = icon if icon.endswith(".icns") else f"{icon}.icns"
                self.assertTrue((ROOT / "Resources" / icon_file).is_file(), f"Info.plist references missing {icon_file}")

        forbidden_fullwidth = re.compile("[\uff0c\uff1b\uff1a\uff01\uff1f\uff08\uff09\uff3b\uff3d]")
        for path in prod_swift_files(include_core=True):
            code = strip_swift_comments(path.read_text("utf-8"))
            self.assertIsNone(
                forbidden_fullwidth.search(code),
                f"{path.relative_to(ROOT)} contains unescaped full-width ASCII-twin punctuation; use \\u{{FF..}}",
            )


class HeaderToolbarGateTests(unittest.TestCase):
    def test_every_window_toolbar_goes_through_the_header_toolbar(self):
        made = re.compile(r"\bNSToolbar\s*\(")
        owners = {str(p.relative_to(ROOT)) for p in prod_swift_files() if made.search(strip_swift_comments(p.read_text("utf-8")))}
        self.assertEqual(owners, {"Helpers/HeaderToolbar.swift"})
        for path in ("Controllers/MainWindowController.swift", "Controllers/PrefsWindowController.swift"):
            self.assertRegex(strip_swift_comments(source(path)), r"\bHeaderToolbar\.install\(on: window, identifier: \"", path)



class LaunchModeGateTests(unittest.TestCase):
    def test_a_file_that_launches_the_app_opens_in_the_editor_mode_chosen(self):
        """I-211: the launch returned as soon as the file was opened, so with the split view chosen its button was lit
        beside a bare editor."""
        launch = code_lines(function_body(source("Controllers/ViewController.swift"), "override func viewDidAppear()"))
        opened = launch.index("appDelegate.openNotes(urls: urls)")
        self.assertEqual(launch[opened + 1:opened + 3], ["applyEditorModePreferenceChange()", "return"])


class RemovedWindowGateTests(unittest.TestCase):
    def test_the_second_main_window_stays_removed(self):
        """I-81, I-89: both lived only in the SwiftUI main window, removed on 2026-12-24; the storyboard one is the
        only main window."""
        self.assertEqual([], [p for p in subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "Shell"], capture_output=True, text=True, check=True).stdout.split()
            if (ROOT / p).exists()])
        for path in [*prod_swift_files(), ROOT / "MiaoYan.xcodeproj/project.pbxproj",
                     ROOT / "MiaoYan.xcodeproj/xcshareddata/xcschemes/MiaoYan.xcscheme"]:
            self.assertNotRegex(path.read_text("utf-8"), r"MiaoYanShell\b|\bShell(Model|WindowController|EditorController)\b",
                                str(path.relative_to(ROOT)))


class RestartAndMenuShortcutGateTests(unittest.TestCase):
    def test_restarting_from_settings_keeps_the_window_size(self):
        """I-227: restarting after a settings change set isFirstLaunch = true, resetting the window to its first size."""
        body = function_body(source("Controllers/BasePrefsViewController.swift"), "func restartToApply")
        self.assertNotRegex(body, r"\bisFirstLaunch\s*=\s*true\b")

    def test_app_delegate_has_no_hidden_key_monitor(self):
        """I-228: a local keyDown monitor in AppDelegate took Shift-Command-T for Pin Note outside the storyboard menus."""
        code = strip_swift_comments(source("Controllers/AppDelegate.swift"))
        self.assertNotRegex(code, r"\badd(?:Local|Global)MonitorForEvents\b")
        storyboard = source("Resources/Localization/Base.lproj/Main.storyboard")
        self.assertRegex(storyboard, r'selector="toggleMagicPPT:"')


if __name__ == "__main__":
    unittest.main()
