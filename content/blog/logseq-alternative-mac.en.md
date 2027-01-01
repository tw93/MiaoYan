If you use Logseq on Mac because you want local Markdown files and bidirectional links, yet find the outliner format, `id::` and `collapsed::` block metadata or database-graph transition heavier than your writing needs, MiaoYan is a lighter native Apple alternative. It opens a plain folder of `.md` files with `[[wikilinks]]`, live title completion, backlinks, `#tag` and `todo:` search, version history and direct Word, PDF, HTML and PPT export. It is not a block outliner, so it intentionally omits block embeds, Datalog queries, spaced-repetition flashcards and PDF annotation.

## Why some Logseq users look for something simpler

Logseq earned a loyal following as an open-source, local-first alternative to Roam Research. At the same time, three recurring issues push writers toward a simpler document editor:

- **Outliner formatting leaks into plain files.** Every paragraph lives as an indented bullet, often alongside `id::` or `collapsed::` property lines. Opening a Logseq `.md` file in another editor, GitHub or a static site generator usually requires cleanup first.
- **Database transition concerns.** As Logseq invests in its [database-backed graph architecture](https://github.com/logseq/logseq) for performance and syncing, users who chose it specifically for simple, human-readable `.md` files on disk sometimes want an app whose only format stays plain Markdown files.
- **Electron footprint versus native Apple apps.** Logseq runs on Electron across desktop platforms; if you only use Mac, iPhone and iPad, a native Swift app needs no bundled browser engine and works with iCloud Drive, Finder Quick Look and Handoff.

## What carries over from Logseq to MiaoYan

- **Local Markdown files in your own folder.** Put your `pages/` and `journals/` folders anywhere on disk or inside iCloud Drive and MiaoYan reads them directly. See [Local-first Markdown notes](/blog/local-first-markdown-notes/).
- **Wikilinks and backlinks.** Standard `[[Note Title]]` links, `[[Title|alias]]`, `[[Title#Heading]]`, automatic link rewrites when you rename a note inside MiaoYan, and clickable backlinks in Note Info at `⌘⌥I`. See [Wikilinks and backlinks](/blog/wikilinks-and-backlinks/).
- **Search and tasks.** Full-text search, `#tag` filtering across inline `#tag` and YAML front matter `tags:`, and `todo:` to list every note with open `- [ ]` checkboxes.
- **Built-in publishing and diagrams.** Split source editor and live preview with `⌘\`, KaTeX math and chemistry, Mermaid, PlantUML and Markmap mind maps, slides with `⌥⌘P`, and direct export to `.docx` Word, PDF, HTML and image.
- **Native Mac, iPhone and iPad.** One App Store purchase covers all three devices over iCloud Drive, while the Mac source stays free and MIT open source on GitHub.

## What stays behind in Logseq

Before switching, check whether you rely on any of these Logseq features:

- **Block-based outlining and `((block-id))` references.** MiaoYan edits documents, not bullet graphs.
- **Queries like `{{query ...}}` and task states `LATER`, `NOW`, `WAITING`.** MiaoYan uses standard Markdown `- [ ]` and `- [x]` checkboxes and `todo:` search.
- **Built-in PDF annotation and flashcards.** Not in MiaoYan.
- **Plugin marketplace and Linux/Windows desktop apps.** MiaoYan is built for macOS, iOS and iPadOS with no plugin system.

If you live inside Logseq queries, PDF highlights or flashcards, stay with Logseq. If you mainly write, link and read plain Markdown notes across Apple devices, MiaoYan stays out of your way.

## How to move a Logseq folder into MiaoYan

1. **Duplicate your graph folder first.** Make a copy in Finder so your Logseq graph stays untouched while you test.
2. **Clean Logseq-specific syntax.** This step is optional, though it tidies up old files fast. Logseq `.md` files often include `id::`, `collapsed::`, `TODO` / `DOING` / `DONE` bullets and top-level bullet indentation. On the Mac, **File > Import** in MiaoYan takes a `.zip` of the copy's `pages/`, `journals/` and `assets/` folders and does this on the way in when it finds Logseq properties such as `id::` or `collapsed::` in the notes, so step 4 is not needed. Without the app, drop individual `.md` files or a zipped copy of `pages/` and `journals/` into MiaoYan's browser-local [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/) to strip block properties, convert tasks to `- [ ]` and `- [x]` and optionally flatten top-level bullets into plain prose.
3. **Check daily note filenames.** Logseq names journal files `2026_12_13.md` with [underscores by default](https://github.com/logseq/logseq/blob/0.10.15/src/main/frontend/date.cljs) unless configured to `YYYY-MM-DD`. Either format opens fine in MiaoYan; renaming `_` to `-` matches ISO dates and works cleanly with [Daily notes in Markdown](/blog/daily-notes-markdown/).
4. **Point MiaoYan at the folder.** Press `⌘,` to open Settings, click **Change** next to **Note Location**, select the copied folder, and click **Restart**.

## Side by side

| | Logseq | MiaoYan |
| --- | --- | --- |
| Storage | Local Markdown/Org files or DB graph | Local folder of plain `.md` files |
| Editing model | Strict block outliner | Source editor with split live preview |
| Links & backlinks | `[[Page]]`, `((block))`, queries, graph | `[[Title]]`, `[[Title\|alias]]`, `[[Title#Heading]]`, backlinks |
| Diagrams & export | Plugins, basic export | Built-in Mermaid, Markmap, KaTeX, Word, PDF, HTML, PPT |
| Platforms & price | macOS, Windows, Linux, iOS, Android; AGPL open source, paid Sync | macOS, iOS, iPadOS; native Swift 6, free MIT Mac app or $12.99 one-time App Store purchase |

### Quick syntax cleanup map

| Logseq syntax | After cleaning for MiaoYan |
| --- | --- |
| `id:: ...`, `collapsed:: true` | Removed (clean prose without internal block metadata) |
| `- TODO ...` / `- DOING ...` / `- DONE ...` | `- [ ] ...` / `- [x] ...` (works with `todo:` search) |
| `2026_12_13.md` journal name | Opens as is, or rename to `2026-12-13.md` |
| `((block-id))` reference | No automatic equivalent; rewrite as `[[Title#Heading]]` if needed |

Logseq's features and licensing reflect its public documentation checked in December 2026.

The Mac app is free and MIT open source on [GitHub](https://github.com/tw93/MiaoYan) and via `brew install --cask miaoyan`, and the [App Store](https://apps.apple.com/app/id6759252269) version lets you download to try up to 5 notes before unlocking Mac, iPhone and iPad once for $12.99 USD or ¥88 CNY with no subscription. For a full look at plain-file Mac editors, see [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/).

## FAQ

### Can MiaoYan open my existing Logseq `pages/` and `journals/` folders?

Yes. Both folders contain ordinary `.md` files, so pointing MiaoYan at a copy of your Logseq directory shows them right away in the sidebar, while skipping hidden folders such as `.git`. The `logseq/` settings folder is not hidden, so leave it out of the copy.

### What happens to Logseq `id::` and `collapsed::` lines?

MiaoYan renders them as plain text unless you remove them. Running a copy of your notes through the browser-local [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/) strips those lines automatically without touching code blocks.

### Does MiaoYan have a free Sync option for iPhone and iPad?

MiaoYan uses your existing iCloud Drive folder rather than charging a separate sync subscription. Keep your notes folder in iCloud Drive and the Mac, iPhone and iPad apps stay in sync automatically.

### Can I keep using Logseq and MiaoYan on the same folder?

For a pure Markdown Logseq graph, both apps read ordinary `.md` files, though Logseq expects every paragraph to be a bullet. If you want full document prose without bullets, it is cleaner to migrate a copy to MiaoYan rather than round-tripping the same file.
