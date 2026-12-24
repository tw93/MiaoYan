To convert a Google Doc to Markdown, open it on a computer and choose File > Download > Markdown (.md). Nothing has to be installed, and the feature is on by default. For one section instead of the whole document, turn on Tools > Preferences > Enable Markdown, select the text, right-click and choose Copy as Markdown. For a Word file or a web page, drop or paste it into MiaoYan's free [HTML and Word to Markdown](/tools/html-to-markdown/) converter, which runs in your browser.

## Google Docs to Markdown, the built-in way

Google added Markdown [import and export to Docs in July 2024](https://workspaceupdates.googleblog.com/2024/07/import-and-export-markdown-in-google-docs.html) for Workspace and personal accounts. The menu names below come from its [help page](https://support.google.com/docs/answer/12014036), read on December 25, 2026.

| What you want | In Google Docs, on a computer |
| --- | --- |
| The whole document as a file | File > Download > Markdown (.md) |
| One section on the clipboard | Select it, right-click, Copy as Markdown |
| A `.md` file turned into a Google Doc | File > Open > Upload, then pick the file |
| Markdown text pasted into a Doc with formatting | Right-click, Paste from Markdown |

If Copy as Markdown is not in the right-click menu, the setting is off. Google ships the two clipboard commands off by default: tick Tools > Preferences > Enable Markdown once and they appear. Download and upload work without it.

Check the downloaded file before you delete anything in Drive. Google's page does not say what happens to pictures, comments or suggestions, so open the `.md` in a plain text editor and look at each image. A very long line that starts with `data:image` is a picture written into the text itself, which makes the file large and hard to edit by hand. To get image files instead, download the same document as Microsoft Word (.docx) and use the Pandoc command below.

## Which route to use

| Source | Shortest route |
| --- | --- |
| A whole Google Doc | File > Download > Markdown (.md) |
| A section of a Google Doc | Copy as Markdown, or an ordinary copy pasted into the [browser converter](/tools/html-to-markdown/) |
| A `.docx` that is mostly text and tables | Drop it on the [browser converter](/tools/html-to-markdown/) |
| A `.docx` with screenshots you need as files | Pandoc with `--extract-media` |
| A web page | Paste into the converter, or straight into MiaoYan |

## Why an ordinary paste turns into broken Markdown

Copying formatted text puts both `text/plain` and `text/html` onto your clipboard. Pasting `text/plain` discards every heading level, link URL, bold word, and table border, while feeding raw `text/html` into an unguarded converter preserves the markup quirks of whichever app generated it:

- Google Docs wraps your entire selection inside one `<b style="font-weight:normal;" id="docs-internal-guid-...">` tag and writes real bold, italic, and strikethrough on inner `<span style="font-weight:700">` or `font-style:italic` elements. Converters that check tag names without reading inline styles wrap the whole document in `**...**` and drop the inner emphasis.
- Desktop Microsoft Word puts lists on the clipboard as `<p style="mso-list:l0 level1 lfo1">` paragraphs starting with `<span style="mso-list:Ignore">·</span>` rather than `<ul>` or `<ol>`. Without reconstructing those `level` markers, nested lists flatten into plain dot-prefixed paragraphs.
- Web selections drag along `<svg>` icons, empty heading permalink `<a href="...#heading"></a>` anchors that become stray URLs, `<nav>` bars, and code-editor `<span>` soup lacking `<pre>` tags.

## When the built-in export is not enough

### 1. Browser conversion for Google Docs, Word, and web pages

Open [HTML and Word to Markdown](/tools/html-to-markdown/) and press `⌘V` anywhere on the page, or click `Open file` (or drop a file) to read a `.docx` or `.html` document under 20 MB. Nothing leaves your browser and nothing is written to `localStorage`.

[Mammoth](https://github.com/mwilliamson/mammoth.js) (`1.13.0`) reads `.docx` files in memory, and both pasted HTML and Word output pass through two cleanup stages:

1. A normalization pass unwraps `docs-internal-guid` and `font-weight: normal` `<b>` wrappers, turns `span[style]` weights, italics, and `line-through` rules into `<strong>`, `<em>`, and `<del>` tags (skipping redundant bold inside headings), and rebuilds consecutive `mso-list` paragraphs by `level` into nested `<ul>` and `<ol>` lists.
2. An allowlist sanitizer rebuilds the DOM keeping only structural tags, safe `href` and `src` schemes, `alt`, `colspan`, and `language-*` code classes. Scripts, styles, SVGs, forms, and frames are removed, table cell pipes become `\|`, spaces in URLs are percent-encoded, and code fences automatically add extra backticks whenever the code inside already contains triple backticks.

Because a `.md` text output cannot store binary image bytes, embedded `.docx` pictures and `data:` images are skipped and counted in the status line (`1 embedded image was left out...`). Click `Copy Markdown`, `Download .md`, or `Save to MiaoYan` on a Mac when done.

### 2. Command-line Pandoc when `.docx` files contain images

A `.docx` file is a ZIP archive storing images inside `word/media/`. To extract both clean Markdown and every embedded picture onto disk, run [Pandoc](https://pandoc.org/MANUAL.html) inside your notes folder:

```bash
pandoc -f docx -t gfm --extract-media=i --wrap=none input.docx -o note.md
```

Here `-f docx` reads Word's styles, tables, footnotes, and equations; `-t gfm` writes GitHub Flavored Markdown pipe tables, task lists, and `~~strikethrough~~` instead of Pandoc grid tables; `--extract-media=i` unpacks images into `i/media/` and rewrites paths in `note.md` (MiaoYan resolves relative image paths from the note's folder, covered in [Markdown image syntax: insert, resize and fix paths](/blog/markdown-images/)); and `--wrap=none` keeps paragraphs on single lines instead of wrapping at 72 columns.

For the reverse conversion back to `.docx`, see [Markdown to Word: Pandoc, reference.docx and MiaoYan exports](/blog/markdown-to-word/). For full workspace exports from Notion or Evernote, see [Export Notion and Evernote to Markdown files](/blog/migrate-notes-to-markdown/).

### 3. Pasting web pages directly into MiaoYan on Mac

When clipping documentation, blog posts, or AI web answers into MiaoYan on Mac ([GitHub](https://github.com/tw93/MiaoYan), [App Store](https://apps.apple.com/app/id6759252269)), `⌘V` runs `HtmlToMarkdown.swift` with three built-in guards:

- It converts clipboard HTML only when block tags (`<h1-h6>`, `<table>`, `<ul>`, `<ol>`, `<blockquote>`, `<pre>`) are present, so syntax-highlighted `<span>` code copied from Xcode or VS Code pastes cleanly as plain text.
- When your cursor sits inside an existing fenced code block, HTML conversion turns off so pasting never nests a second fence inside the first.
- Copying a single heading line from a web page pastes just its words without `#` marks, and empty permalink icon links are stripped.

Press `⇧⌘V` (`Edit > Paste and Match Style`) whenever you want unformatted plain text. Because the Mac app parses clipboard HTML with Foundation's HTML tidy and does not yet include the browser tool's `docs-internal-guid` and `mso-list` pass, use Copy as Markdown in Google Docs, and run desktop Word copies through [HTML and Word to Markdown](/tools/html-to-markdown/) before pasting into a note.

## What to check after converting

1. Check merged cells in tables. GFM pipe tables cannot express `rowspan`, so merged Word cells flatten row by row; review wide tables in split preview (`⌘\`).
2. Check visual headings. Paragraphs manually enlarged to bold 16pt in Word instead of using `Heading 1` or `Heading 2` styles convert as bold paragraphs rather than `##` headings.
3. Re-save legacy `.doc` binaries as `.docx` in Word, Pages, or LibreOffice first, since both Mammoth and `pandoc -f docx` expect XML-based `.docx` archives.

## FAQ

### Can Google Docs export to Markdown directly?

Yes. On a computer, File > Download > Markdown (.md) saves the whole document, and it is on by default for personal and Workspace accounts. [Google's help page](https://support.google.com/docs/answer/12014036) lists it together with Copy as Markdown, Paste from Markdown and uploading a `.md` file.

### Why is Copy as Markdown missing in my Google Doc?

It is off until you turn it on. In that document, open Tools > Preferences, tick Enable Markdown, then right-click the selected text again.

### Does the online HTML and Word to Markdown tool upload my `.docx` file?

No. Mammoth and the converter run entirely inside your browser tab, no file bytes leave your device, and nothing is kept in `localStorage`.

### Why did pasting from Google Docs directly into a Markdown editor make everything bold?

Google Docs wraps copied HTML in `<b style="font-weight:normal" id="docs-internal-guid-...">`, and a converter that only reads tag names takes that for bold. Use Copy as Markdown instead of an ordinary copy, or paste into [HTML and Word to Markdown](/tools/html-to-markdown/) first so that outer tag is unwrapped while real inline bold and italic styles are preserved.

### How do I handle `.emf` or `.wmf` clipart extracted by Pandoc?

`pandoc --extract-media=i` saves `.emf` and `.wmf` files to disk, though Markdown previews cannot render Windows metafiles directly. Convert them to `.png` with LibreOffice or ImageMagick and update the file extension in `note.md`.

### How do spreadsheet tables from Excel or Numbers convert?

Copied spreadsheet ranges carry an HTML `<table>`, which both MiaoYan and `/tools/html-to-markdown/` convert into a GFM pipe table; for interactive row editing and CJK column alignment, use the [Markdown table generator](/tools/markdown-table-generator/).
