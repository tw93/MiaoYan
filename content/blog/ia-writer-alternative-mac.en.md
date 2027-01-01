If iA Writer's single-sheet focus feels narrow once your drafts grow into a multi-folder library of technical notes, diagrams, and linked project docs, MiaoYan is a native Mac, iPhone, and iPad alternative that opens the exact same plain-text `.md` files. You gain a three-column folder and note-list workspace, a 60fps side-by-side split preview (`⌘\`) with Mermaid, Markmap, PlantUML, and KaTeX, a backlinks list for `[[wikilinks]]`, and Reveal.js slide decks from `---` separators. In return, you give up iA Writer's parts-of-speech Syntax Control, Style Check, Content Blocks, and direct blog publishing. Because both apps work directly on folders in Finder and iCloud Drive, switching or using both side by side takes two minutes and zero conversion.

## What iA Writer does better than almost anything else

iA Writer was built around linear prose rather than note management, and three capabilities set it apart:

- Hiding the library organizer when typing starts, dimming surrounding lines in Focus Mode, and setting drafts in custom Mono, Duo, and Quattro typefaces so the window feels like one sheet of paper.
- Running local Syntax Control to color-code English parts of speech (nouns, verbs, adjectives, adverbs, conjunctions) alongside Style Check to flag filler phrases, clichés, and redundancies.
- Transcluding external chapters, CSV tables, or figures via `/Chapter-01.md` or `/figures/chart.png` Content Blocks, and publishing directly to WordPress, Ghost, Medium, and Micro.blog.

If your main work is writing English essays or book chapters and pushing them straight to Ghost or WordPress, staying with iA Writer makes complete sense.

## Why technical and note-heavy writers switch to MiaoYan

Writers usually look for an alternative when twenty essays turn into hundreds of interconnected engineering specs, meeting logs, and study notes. Broader editor trade-offs are covered in [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/), [Typora alternatives on Mac](/blog/typora-alternative-mac/), [A Bear alternative for Mac](/blog/bear-alternative-mac/), and [A Ulysses alternative](/blog/ulysses-alternative-mac/). Against iA Writer specifically, six differences matter day to day:

| Capability | iA Writer | MiaoYan |
| --- | --- | --- |
| Workspace layout | Collapsible Organizer + single sheet, separate Preview | Persistent three-column folders, note list, and editor (`⌘1`, `⌘2`) |
| Live preview | Separate Preview toggle or window | Side-by-side 60fps scroll-synced split preview (`⌘\`) on Mac and iPad |
| Math and diagrams | KaTeX math; no built-in Mermaid or mind maps | Bundled offline KaTeX and Mermaid, plus Markmap and PlantUML on Mac |
| Linking and search | [Wikilinks with autocomplete](https://ia.net/writer/support/library/wikilinks) on Mac, iPhone and iPad, hashtags, `/file.md` Content Blocks | `[[Title]]` completion, a backlinks list, links rewritten on rename, `#tag` and `todo:` filters |
| Presentations | None | `---` separators launch Reveal.js slides (`⌥⌘P`) |
| Licensing & price | Proprietary; separate desktop and mobile purchases | Free MIT Mac app ([GitHub](https://github.com/tw93/MiaoYan) / Homebrew); [App Store](https://apps.apple.com/app/id6759252269) free to read and try 5 notes, then $12.99 USD (¥88 CNY) one-time universal unlock for Mac, iPhone and iPad |

MiaoYan also adds details tailored to technical notebooks: Note Info counts words, characters, paragraphs, and reading time above clickable backlinks; pasted screenshots save to `i/` or upload straight to S3 or Cloudflare R2 (with secrets stored in your Mac Keychain); and terminal or AI-agent users get the `miao` CLI (`list`, `search`, `tags`, `todos`, `backlinks`, `cat`, `open`, `new`, with `--json` support).

## Opening an existing iA Writer folder in MiaoYan

Unlike database-backed note apps, iA Writer stores ordinary `.md` and `.txt` files on disk, either inside `iCloud Drive > iA Writer` in Finder or inside external folders added under its `Locations` sidebar.

1. Duplicate your notes in Finder first to test safely, or move them into a neutral iCloud Drive folder such as `iCloud Drive > MiaoYan` so Mac, iPhone, and iPad share one folder outside iA Writer's app container.
2. On Mac, press `⌘,` to open MiaoYan Settings, click `Change` beside `Note Location` in `General`, choose that folder, and click `Restart`. Subfolders appear immediately in the left sidebar.
3. On iPhone and iPad, notes inside `iCloud Drive > MiaoYan` attach automatically on launch, download `.icloud` placeholders and `i/` attachments offline, and sync reading position via Apple Handoff. For any other folder, pick `Settings > Library > Choose Folder`.

## What syntax carries over and what differs

### Carries over without edits

Standard CommonMark and GFM syntax (ATX headings, emphasis, strikethrough, language-tagged code fences, pipe tables, and `- [ ]` task lists) renders identically, and task boxes can be ticked directly in MiaoYan's preview or source editor. Both apps also support `==highlighted text==` marks, `[^1]` footnotes with `[^1]: ...` definitions (with inline footnote previews in MiaoYan), `$...$` and `$$...$$` KaTeX math, and hidden YAML `---` front matter.

### Needs a quick check

iA Writer's slash-prefixed Content Blocks (`/Chapter-01.md` or `/charts/q3.png "Revenue"` alone on a line) are proprietary transclusions rather than CommonMark links, so MiaoYan displays them literally as text. List every Content Block across a copy of your folder with `ripgrep`:

```bash
rg -n --glob '*.md' '^/[^\s]+\.(md|txt|csv|png|jpg|jpeg|gif|webp|pdf)' .
```

Rewrite chapter embeds into `[[Chapter-01]]` wikilinks, image lines into standard `![Revenue](charts/q3.png)` syntax, and `.csv` embeds into GFM pipe tables. Also check `Settings > Editor > Line Breaks` in MiaoYan (`Every Newline` vs `GitHub Style`) so single Return presses match how you spaced paragraphs in iA Writer.

## When to stay with iA Writer, and when to move

Stay with iA Writer if you rely on Syntax Control and Style Check, compile manuscripts from `/file.md` Content Blocks, need a Windows app, or publish straight to Ghost, WordPress, or Medium. Switch to MiaoYan (or run both on the same folder) when you want a fast three-column notebook with live Mermaid, Markmap, KaTeX, `[[wikilinks]]`, and `---` slide decks. Install the free MIT Mac app via [GitHub](https://github.com/tw93/MiaoYan) or `brew install --cask miaoyan`, or get the universal Mac, iPhone, and iPad build on the [App Store](https://apps.apple.com/app/id6759252269) (free to read and try up to 5 notes, then $12.99 USD / ¥88 CNY once with no subscription).

## FAQ

### Can I keep using iA Writer and MiaoYan on the same folder?

Yes. Add the shared folder to iA Writer's `Locations` and set the same path as MiaoYan's `Note Location`, avoiding simultaneous edits to the exact same file on both apps at once.

### Does MiaoYan highlight parts of speech or flag filler words?

No. MiaoYan highlights Markdown syntax tokens in the source editor and provides `Edit > Clean Typography` (`清理排版`) for CJK-Latin spacing and punctuation, leaving prose style choices to you.

### How does MiaoYan's iPhone and iPad app differ from iA Writer's mobile app?

iA Writer opens directly into an editor, whereas MiaoYan opens notes in a book-typeset reader first, lets you tick tasks or double-tap any paragraph to edit at that exact line, and adds `Share as Image` cards plus iPad Split View (`⌘\`).

### What if I need to export a `.docx` file like iA Writer does?

MiaoYan has exported `.docx` from its Export menu since version 4.16, next to HTML, PDF, PNG image, and PPT PDF. Without the app, the browser [Markdown to Word](/tools/markdown-to-word/) tool or Pandoc writes one from the same `.md` file.
