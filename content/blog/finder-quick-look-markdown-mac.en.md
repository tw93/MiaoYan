Pressing Space on a `.md` file in Finder opens a Quick Look preview. By default macOS shows raw plain text with hashtags, pipe tables and backticks untouched, unless an app registers a Quick Look preview extension for Markdown. Installing an extension such as MiaoYan (V4.14.0 and later) renders `.md` files offline as formatted pages in Finder, with headings, tables, checklists, GitHub Alerts and syntax-highlighted code.

## How macOS Finder Quick Look renders Markdown

Modern macOS uses sandboxed `QLPreviewProvider` extensions rather than legacy `.qlgenerator` bundles. When you select a Markdown file and press Space:

1. Finder matches the file's Uniform Type Identifier (UTI) against installed Quick Look preview extensions.
2. The extension runs in its own isolated sandbox process and receives read access only to that single file.
3. For data-based providers (`QLIsDataBasedPreview`), the extension converts the file into HTML or PDF data in memory and hands it back to Finder to display.

In MiaoYan's extension (`MiaoYanQuickLook`), `PreviewProvider.swift` reads up to 5 MB of the file so an accidental multi-gigabyte log never stalls Finder, decodes its text encoding with `NoteText.decode`, and returns a self-contained HTML page sized at 820 by 960 points.

## What MiaoYan Quick Look renders offline

| Element | In Finder Quick Look | Notes |
| --- | --- | --- |
| Headings, bold, italic, links | Yes | Parsed natively with `CMarkGFM` |
| Tables, strikethrough, autolinks, task lists | Yes | Enabled via GFM extensions (`table`, `strikethrough`, `autolink`, `tasklist`, `tagfilter`) |
| `==highlight==` and GitHub Alerts (`[!NOTE]`) | Yes | Styled to match MiaoYan's preview |
| `[[Note\|alias]]` wikilinks | Shows display label | Handled before table parsing so the pipe never splits a cell |
| Code blocks | Yes, highlighted | Zero-JavaScript highlighter (`QuickLookSyntaxHighlighter`) |
| Light and dark appearance | Follows macOS | Warm paper `#FDFCF9` in light mode, charcoal `#1E1D1B` in dark mode |
| Relative local images (`i/photo.png`) | Quiet placeholder pill | Finder grants access to the `.md` file only, not sibling folders |

Because the extension runs completely offline with zero JavaScript, previews appear quickly and cannot execute scripts inside a downloaded Markdown file.

## Why relative images do not load in Finder

This surprises almost everyone the first time they press Space on a note containing `![diagram](i/diagram.png)`. Finder's Quick Look sandbox grants the extension permission to read the selected `.md` file alone. It intentionally blocks reads to sibling directories like `i/` or `assets/`.

Instead of showing a broken `[?]` icon, MiaoYan renders a quiet paper pill naming the image file. To see local images alongside your prose, double-click to open the file in MiaoYan, or check [How to open a .md file on Mac](/blog/open-md-file-mac/) for other options.

## How to enable or fix Markdown Quick Look

If pressing Space still shows raw Markdown or a blank pane, check these steps in order.

### 1. Launch the app once and enable the extension

macOS only registers a bundled Quick Look extension after the host app has been moved to `/Applications` and opened at least once. Then check:

**System Settings > General > Login Items & Extensions > Quick Look**

Make sure **MiaoYan Quick Look** is toggled on. If another Markdown app also provides a Quick Look extension, macOS may pick that one instead; toggle off competing extensions you do not want to use.

### 2. Inspect which extension owns your file

Run these read-only commands in Terminal:

```bash
mdls -name kMDItemContentType ~/path/to/note.md
qlmanage -m plugins | grep -i -E "markdown|miaoyan"
```

The first command prints the UTI macOS assigned to the file (typically `net.daringfireball.markdown`). The second lists registered preview extensions.

### 3. Reset the Quick Look cache

After updating macOS or installing a new app version, Finder sometimes caches the old plain-text previewer. Reset it and test your file directly:

```bash
qlmanage -r
qlmanage -p ~/path/to/note.md
```

If `qlmanage -p` renders cleanly while Finder still shows raw text, relaunch Finder (`Option` + right-click Finder in the Dock > **Relaunch**).

## When to use Quick Look vs other previews

| Task | Best option |
| --- | --- |
| Skim a `.md` file in Finder without opening an app | Finder Quick Look (`Space`) |
| Read local files with Mermaid, KaTeX, or live reload | [Markdown Viewer](/tools/markdown-viewer/) or the [Chrome](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee) / [Edge](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki) extension |
| Edit, search and view local `i/` attachments | MiaoYan on Mac ([Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/) and [local-first guide](/blog/local-first-markdown-notes/)) |

## FAQ

### Why is my Finder Quick Look still showing raw Markdown text?

First open MiaoYan once from `/Applications`, then check **System Settings > General > Login Items & Extensions > Quick Look** to confirm MiaoYan Quick Look is enabled. If it is already on, run `qlmanage -r` in Terminal and relaunch Finder.

### Why do local images show as a small pill instead of the picture?

Finder's sandbox gives a Quick Look extension access only to the single `.md` file you selected, not to sibling folders such as `i/`. MiaoYan shows a filename pill instead of a broken image box.

### Does Quick Look run JavaScript or connect to the network?

No. `MiaoYanQuickLook` renders HTML with zero JavaScript, offline syntax highlighting, and no network access.

### What happens if I press Space on a huge `.md` file?

`PreviewProvider.swift` caps reads at 5 MB (`5 * 1024 * 1024` bytes) so Finder stays responsive even on oversized logs or exported transcripts.
