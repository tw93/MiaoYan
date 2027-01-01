Seven open-source Markdown editors are worth trying on a Mac, and what you write decides between them. MiaoYan is for a folder of notes with split preview, math, diagrams and Finder Quick Look, MarkEdit for a minimal TextEdit-style single-document editor, Zettlr for papers with citations, MarkText for seeing formatting as you type, VS Code for docs beside code, CotEditor for quick plain-text edits, and MacDown 3000 for a classic two-pane window. All of them read ordinary `.md` files, so you can point two of them at a copy of the same folder and compare. I make MiaoYan, so its section says where it does not fit as well as where it does.

## What open source and runtime architecture change on a Mac

Two technical details separate open-source Mac editors more than theme screenshots do. First is how the license applies to the binary you run. Permissive licenses such as MIT and Apache-2.0 let anyone inspect, fork, and redistribute code, while GPL-3.0 requires derivative builds to stay under GPL-3.0. Check whether the binary matches the repository: the [`microsoft/vscode`](https://github.com/microsoft/vscode) repository is MIT-licensed, the official VS Code download comes under [a separate Microsoft license](https://code.visualstudio.com/license), and [VSCodium](https://vscodium.com/) builds MIT-licensed binaries from that source with telemetry turned off. MiaoYan's Mac codebase is MIT-licensed on [GitHub](https://github.com/tw93/MiaoYan) and ships via Homebrew, while the [App Store](https://apps.apple.com/app/id6759252269) edition adds the iPhone and iPad apps, free to download with one unlock for all three.

Second is the editing stack. Native macOS editors such as MiaoYan and CotEditor are compiled Swift binaries built on AppKit's `NSTextView`, so macOS handles font smoothing, trackpad scrolling, CJK input methods, Services, and Cocoa text keys (`⌃A`, `⌃E`, `⌃K`) directly, while HTML previews share the system `WKWebView`. Electron editors such as MarkText and Zettlr bundle Chromium and Node.js inside `.app/Contents/Frameworks`, which gives them the same rendering on macOS, Windows, and Linux, along with a larger app and several helper processes. The [measured size and memory](/blog/mac-markdown-editor-benchmark/) of four of the editors below show how much that comes to.

Verify architecture and runtime frameworks on any installed app from Terminal:

```bash
file /Applications/MiaoYan.app/Contents/MacOS/MiaoYan
ls /Applications/MiaoYan.app/Contents/Frameworks
```

A native Apple Silicon or Universal binary reports `Mach-O 64-bit executable arm64`, while an Electron app shows `Electron Framework.framework` inside `Frameworks`.

## Comparing the active open-source options

| Editor | Price & license | Runtime stack | Best fit | Main caveat |
| --- | --- | --- | --- | --- |
| [MiaoYan](https://github.com/tw93/MiaoYan) | Free MIT on Mac; optional $12.99 (¥88) one-time App Store unlock adds iPhone & iPad | Native Swift 6 (AppKit) | A folder of notes with split preview, offline KaTeX/Mermaid, Quick Look, PPT & CLI | Apple only; no WYSIWYG, no plugins |
| [MarkEdit](https://github.com/MarkEdit-app/MarkEdit) | Free, MIT | Native macOS shell + CodeMirror 6 | Fast TextEdit-style single `.md` editing on huge files (~4 MB app) | No folder library; preview needs an extension; latest release targets macOS 26+ |
| [Zettlr](https://github.com/Zettlr/Zettlr) | Free, GPL-3.0 | Electron | Academic writing with Zotero and Pandoc | More interface than plain notes need |
| [MarkText](https://github.com/marktext/marktext) | Free, MIT | Electron | Seeing the formatting while you type | Four years without a release until 2026 |
| [VS Code](https://github.com/microsoft/vscode), [VSCodium](https://vscodium.com/) | Free (MIT source; VSCodium MIT binary) | Electron | Docs inside a code repository | An IDE around your notes |
| [CotEditor](https://github.com/coteditor/CotEditor) | Free, Apache-2.0 code | Native Swift | Quick edits, encodings, regex | No preview; needs macOS 26 |
| [MacDown 3000](https://github.com/schuyler/macdown3000) | Free, MIT | Native Objective-C | One file, source beside preview | No note library |

Every row links to the project itself. Licenses, versions and system requirements were checked against each repository through January 1, 2027.

### MarkEdit

[MarkEdit](https://github.com/MarkEdit-app/MarkEdit) bills itself as TextEdit dedicated to Markdown. It pairs native macOS window chrome, Shortcuts and AppleScript support with [CodeMirror 6](https://codemirror.net/) for fast multi-caret editing and huge files in a ~4 MB bundle (v1.38.0 released December 2026, MIT). Unlike a notebook app, MarkEdit opens individual documents with no folder sidebar, no built-in split preview (preview and syntax hiding come from optional extensions), and no iPhone or iPad companion; current builds target macOS 26+, with separate release tags kept for macOS 12 through 15.

### Zettlr

[Zettlr](https://www.zettlr.com/) is made for academic writing. It takes citations from Zotero, JabRef and Juris-M, comes with Pandoc bundled for Word, PDF and LaTeX output, and its [editor](https://docs.zettlr.com/en/editor/) renders math and Mermaid in place. If a `.bib` file drives your writing, start here. If you have no reference manager, a good part of the interface is not for you.

### MarkText

[MarkText](https://github.com/marktext/marktext) is the closest open-source option to Typora: one pane that hides the Markdown marks as you type, a source mode when you need them, KaTeX math, and [Mermaid and Vega charts](https://marktext.me/). Its release history has a long gap, from 0.17.1 in March 2022 to 0.19.0 in May 2026, and it has kept releasing since, with 0.24.0 on December 1, 2026. Guides written during that gap call it abandoned, so check the date on anything you read about it. Try long tables and your own input method first; [Typora alternatives on Mac](/blog/typora-alternative-mac/) covers the choice between WYSIWYG and split preview.

### VS Code and VSCodium

When `README.md` and the specs sit in a git repository, the editor you already have open is a good answer. The [built-in preview](https://code.visualstudio.com/docs/languages/markdown) opens beside the source with `⌘K V` and renders KaTeX and Mermaid without an extension, and there is an experimental editor that lets you type into the rendered page. It has no note list and no reading view made for prose.

### CotEditor

[CotEditor](https://coteditor.com/) is a native Swift plain-text editor for encodings, line endings and regular expressions. It colors Markdown syntax but does not render it, so there is no preview, math or diagram support. The current release requires macOS 26 or later, and the app icon and images are under CC BY-NC-ND 4.0 rather than the Apache license of the code.

### MacDown and MacDown 3000

[MacDown](https://github.com/MacDownApp/macdown) made the two-pane Markdown window familiar on the Mac: one file, source on the left, preview on the right. Its last stable release is 0.7.3 from January 2020. [MacDown 3000](https://macdown.app/) carries it on as a universal binary for macOS 11 and later, still under MIT, with 3000.0.9 released on December 21, 2026.

### MiaoYan

[MiaoYan](https://github.com/tw93/MiaoYan) keeps a folder of `.md`, `.markdown` and `.txt` files in three columns: folders, notes, and a native Swift 6 source editor with a 60fps synced split preview (`⌘\`) and a dockable table of contents (`⌘5`). KaTeX, Mermaid and Markmap are bundled and work offline, a native macOS [Finder Quick Look extension](/blog/finder-quick-look-markdown-mac/) renders `.md` files when you press Space in Finder, `[[wikilinks]]` complete as you type and follow a rename, search understands `#tag` and `todo:`, a note with `---` separators plays as slides (`⌥⌘P`), exports cover Word (`.docx`), HTML, PDF and PNG, and terminal or AI-agent users get the `miao` CLI (`list`, `search`, `tags`, `todos`, `backlinks`, `cat`, `open`, `new`). It requires macOS 12 or later.

[[figure:miaoyan-split-en|MiaoYan with folders on the left, the note list beside it, Markdown source in the middle and the rendered note with a Mermaid diagram on the right.|MiaoYan with a folder of notes, the source, and the rendered page.]]

Look elsewhere if you want any of these: formatting rendered in place (MarkText), citations (Zettlr), a plugin system or a Windows or Linux version (VS Code), or offline PlantUML, since MiaoYan sends that one diagram type to the public plantuml.com server. To see how it renders before installing anything, drop a file into the browser [Markdown viewer](/tools/markdown-viewer/). Closed-source apps are compared in [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/) and [A lighter Obsidian alternative for Mac](/blog/obsidian-alternative-mac/).

## Setting up and verifying zero lock-in

Homebrew has a cask for each of them. Install only the ones you want to try:

```bash
brew install --cask miaoyan
brew install --cask markedit
brew install --cask zettlr
brew install --cask mark-text
brew install --cask vscodium
brew install --cask coteditor
brew install --cask macdown-3000
```

In MiaoYan, press `⌘,`, click `Change` beside `Note Location` in General, select a folder, and click `Restart`. Before moving a library to any editor, run three checks on a copy of the folder:

1. Check line-break behavior. MiaoYan defaults `Line Breaks` (Settings > Editor) to `Every Newline`; switch it to `GitHub Style` if your files expect CommonMark soft breaks.
2. Check image paths. Standard relative paths (`./assets/chart.png`) work across Zettlr, VS Code, MarkText, and MiaoYan, whereas screenshots pasted into MiaoYan default to `i/` as `![name](/i/name.png)` unless uploaded to S3 or R2.
3. Open one note containing a GFM table, `$E = mc^2$`, and a `mermaid` block in the editor you are testing, change one word, save, and open it in a plain-text editor such as CotEditor to see whether anything else in the file changed.

## FAQ

### How does the open-source MiaoYan Mac build differ from the App Store version?

Both run the same Mac editor code. Installing from [GitHub](https://github.com/tw93/MiaoYan) or Homebrew (`brew install --cask miaoyan`) gives you the free MIT Mac app, while the [App Store](https://apps.apple.com/app/id6759252269) edition lets you download to try up to 5 notes and unlock Mac, iPhone and iPad permanently for $12.99 USD (¥88 CNY) once, adding Handoff across all three devices and automatic store updates with no subscription.

### Why is Obsidian missing from an open-source Markdown list?

Many Obsidian community plugins are open source on GitHub, but the Obsidian desktop and mobile apps themselves are closed source. They are [free for personal and commercial use](https://obsidian.md/license), which is a different thing.

### Can I open the same notes folder in MiaoYan and VS Code or Zettlr?

Yes. All three read plain `.md` files, and MiaoYan skips hidden folders like `.vscode` and `.git`. Avoid editing the same note in two apps simultaneously; if an external edit lands on disk, MiaoYan backs up unsaved text into `.miaoyan-conflicts`.

### What happens if an open-source editor stops being maintained?

Because notes stay ordinary `.md` files in Finder rather than rows in a private database, nothing needs exporting: point another Markdown editor at the folder, or build and fork the source under its license.
