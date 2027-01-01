If you want to leave Ulysses without giving up a native app across Mac, iPhone, and iPad, export your groups as standard `.md` files and open that folder in an editor built on plain files. MiaoYan reads an ordinary folder in Finder or iCloud Drive, syncs across Apple devices through your own cloud folder, and carries no recurring subscription. You trade Ulysses's scene-gluing book tools and direct blog or ePub publishing for standard GitHub Flavored Markdown, offline math and diagrams, and a one-time App Store purchase (or the free MIT-licensed Mac app). Everything said about Ulysses here links to its own help pages, read on December 25, 2026.

## What Ulysses does well

Three features are hard to find in a folder-based Markdown editor:

- **Fluid sheet splitting and gluing.** Ulysses calls documents "sheets" rather than files. Right-click in the text and choose `Split Here…` to [cut a chapter in two](https://help.ulysses.app/en_US/the-library/567894-sheets-groups), or select several scenes in the sheet list and choose `Merge Sheets` or `Glue Sheets`. Glued sheets stay separate but read and export as one.
- **Writing goals and material sheets.** The dashboard attaches [word or character targets and deadlines](https://help.ulysses.app/en_US/the-dashboard/goals) to a sheet, a group or a project, and a sheet marked as Material is left out of statistics, goals and exports.
- **Styled export and CMS publishing.** [Export (`⇧⌘P`)](https://help.ulysses.app/en_US/export-publishing/export) applies a style and writes PDF, DOCX, HTML, ePub or text, and [publishing](https://help.ulysses.app/en_US/export-publishing/publishing) sends a draft with its images and tags straight to WordPress, Ghost, Medium, or Micro.blog.

## Why writers look for an alternative

Three things tend to decide it for technical writing and long-lived notes:

1. **Subscription lock-out.** Ulysses [costs $5.99 a month or $39.99 a year](https://ulysses.app/pricing/), with a separate student price. When the subscription ends the app goes into [read-only mode](https://help.ulysses.app/en_US/subscription-synchronization/read-only-mode-what-does-that-mean): you can read and export every sheet, but not create or edit one.
2. **A library instead of a folder.** Ulysses describes itself as [a library-based app](https://help.ulysses.app/en_US/the-library/external-folders): what you see under iCloud and On My Mac lives in that library, in its own sheet format. A folder you can open in Finder, search with `rg` or keep in Git has to be added separately, as an External Folder.
3. **Markdown XL syntax drift.** Native sheets use [Markdown XL](https://help.ulysses.app/en_US/dive-into-editing/markdown-xl) rather than CommonMark or GFM: `::text::` for highlights, `||text||` for deletions, `++comment++` and `%%` for comments, `{text}` for annotations, and `(img)` or `(fn)` tags for images and footnotes. Outside Ulysses, those markers render as literal punctuation.

## Export your Ulysses library to plain Markdown

Even a read-only Ulysses install lets you export everything. Write into a fresh folder so your original library stays untouched.

### Route 1: Export, which also works after the subscription ends

1. Create an empty folder in Finder, such as `~/Documents/UlyssesExport`, with one subfolder per Ulysses group.
2. In Ulysses select the sheets of one group, holding `⇧` to pick several, and press `⇧⌘P`.
3. Choose `Text`, then `Markdown` for sheets that are only words, or `TextBundle` for sheets with pictures. Ulysses's [export page](https://help.ulysses.app/en_US/export-publishing/export) says both keep the Markdown, and that TextBundle can take your images along.
4. Save into the matching subfolder, and open the result before doing the next group, so you know whether several sheets came out as one file or many.

A `.textbundle` is a folder with the text and an `assets/` directory. In Finder, right-click it and choose `Show Package Contents` if it opens as a single item.

### Route 2: An External Folder, while you still have a subscription

Turn on `External Folders` in `Ulysses > Settings > Sidebar`, click `Add Folder…` and pick the empty folder. [Markdown is the default format](https://help.ulysses.app/en_US/the-library/external-folders) there, with `.md` as one of the extensions, and sheets you keep in it are ordinary files that Finder and other apps can open. The same page lists what a Markdown file in that folder cannot hold: local images, attached notes, sheet goals, comments, annotations and highlights. Move one small group first and compare it with the original, because Ulysses does not back up external folders.

## Clean leftover Markdown XL markers

Most export styles leave the editorial tags out. If you copied raw Markdown XL text or exported with a style that keeps revision marks, duplicate the folder in Finder (`⌘D`) as a backup and scan with `ripgrep` first:

```bash
cd ~/Documents/UlyssesExport
rg -n --glob '*.md' '(::[^:\n]+::|\|\|[^|\n]+\|\||\+\+[^+\n]+\+\+|^%%)' .
```

Read the matches before changing anything, because `a::b` in code looks the same as a highlight. On lines that are not Markdown pipe tables (`/^[^|]/`), you can convert `::highlight::` into `==highlight==` (which MiaoYan renders as `<mark>`) and `||deletion||` into GFM `~~strikethrough~~`, while wrapping inline `++comments++` in standard HTML comments:

```bash
find . -name '*.md' -exec sed -i '' -E \
  -e 's/::([^:]+)::/==\1==/g' \
  -e '/^[^|]/s/\|\|([^|]+)\|\|/~~\1~~/g' \
  -e 's/\+\+([^+]+)\+\+/<!-- \1 -->/g' {} +
```

If you exported `.textbundle` or `.textpack` packages for image notes, MiaoYan on Mac (V4.19 and later) imports `.textbundle`, `.textpack` and unzipped directories directly via File > Import, moving `assets/` images into `i/` and rewriting links automatically. If you are cleaning files manually or migrating notes from Notion, Roam or Obsidian at the same time, you can also run them through the browser [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/).

## Open the folder in MiaoYan across Mac, iPhone, and iPad

Once your drafts sit in normal folders, point MiaoYan at them:

1. Move the folder where you want it to live long term, such as `iCloud Drive/MiaoYan` for Apple-device sync or `~/Documents/Notes` for a local-only Mac setup.
2. Open MiaoYan on Mac, press `⌘,` for Settings, click `Change` beside `Note Location`, select the folder, and click `Restart` in that row.
3. On iPhone and iPad, install MiaoYan from the App Store; when iCloud Drive is enabled, it opens the same `MiaoYan` folder automatically (or pick any folder in the Files app).

| Feature | Ulysses | MiaoYan |
| --- | --- | --- |
| Pricing | Monthly ($5.99) or annual ($39.99) subscription | Free MIT Mac app on [GitHub](https://github.com/tw93/MiaoYan) / Homebrew; [App Store](https://apps.apple.com/app/id6759252269) free to read and try 5 notes, then $12.99 USD (¥88 CNY) one-time universal unlock for Mac, iPhone and iPad |
| Default storage | Its own library, with External Folders as an option | Plain `.md` files in any Finder or iCloud Drive folder |
| Markup dialect | Markdown XL (`::`, `||`, `++`, `(img)`) | CommonMark + GFM + `==highlight==`, footnotes, `[[wikilinks]]` |
| Math and diagrams | [LaTeX equations between `$$`](https://help.ulysses.app/en_US/dive-into-editing/writing-equations); no diagram syntax in its help pages | Offline KaTeX 0.16.47 (`mhchem`), Mermaid, Markmap, PlantUML |
| Long-form extras | Split/glue sheets, word-count goals | Three-column folders, Info word/reading-time counts, `---` PPT slides |
| Exports | PDF, DOCX, ePub, HTML, text, blog publishing | Word, PDF, HTML, long PNG, PPT PDF; no ePub |

[[figure:miaoyan-split-en|MiaoYan on the Mac with folders and the note list on the left, the Markdown source in the middle and the rendered page on the right.|MiaoYan on the Mac: folders and notes, the Markdown source, and the rendered page beside it.]]

In daily use, MiaoYan keeps the three-column layout (`⌘1` folders, `⌘2` note list) while pairing Markdown source with a synced split preview (`⌘\` on Mac and iPad). Handoff picks up your place across Mac, iPhone, and iPad, pins sync via iCloud, and Note Info lists word, character, paragraph, and reading-time counts alongside clickable `[[Title]]` backlinks. When a publisher wants `.docx`, File > Export > Word writes one with editable headings, tables and equations; [Markdown to Word](/blog/markdown-to-word/) covers setting a house style with Pandoc.

## When to stay with Ulysses

Stay with Ulysses if gluing and splitting scene sheets is how you draft books, if you build ePubs inside your editor, or if direct Ghost and WordPress publishing saves you weekly work. Move to plain `.md` files and MiaoYan if you want an archive you can open in Finder and edit without an active subscription, or if your notes need Mermaid diagrams and wikilinks. Compare other options in [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/), [A Bear alternative for Mac](/blog/bear-alternative-mac/), and [Local-first Markdown notes](/blog/local-first-markdown-notes/).

MiaoYan is free and MIT open source on Mac via [GitHub](https://github.com/tw93/MiaoYan) (`brew install --cask miaoyan`), and the [App Store](https://apps.apple.com/app/id6759252269) edition lets you read freely and try writing up to 5 notes before unlocking Mac, iPhone, and iPad permanently for $12.99 USD (¥88 CNY) once with no subscription.

## FAQ

### Can I export my notes after my Ulysses subscription expires?

Yes. Ulysses says [read-only mode](https://help.ulysses.app/en_US/subscription-synchronization/read-only-mode-what-does-that-mean) lets you read all existing content and export it in any of the available formats.

### Why not just use External Folders inside Ulysses?

You can, as long as you keep the subscription, since read-only mode covers editing there as well. Markdown files in an External Folder [cannot hold local images, highlights, comments or annotations](https://help.ulysses.app/en_US/the-library/external-folders), and Ulysses does not back them up automatically.

### How do Ulysses keywords map to MiaoYan?

MiaoYan reads `#topic` in the text and `tags` in YAML front matter, and searching `#topic` filters matching notes across folders. Check one exported sheet to see whether its keywords came along; if they did not, add them to the front matter.

### Does MiaoYan have typewriter scrolling?

No. Hide the sidebar and note list with `⌘1` and `⌘2` for distraction-free single-column writing, or press `⌘\` for split preview.
