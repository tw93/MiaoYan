If you want to leave Bear but keep writing Markdown on a Mac, the move is to export your notes as `.md` files and open the folder in an editor that reads plain files. MiaoYan does this: folders are your categories, every note is a file, and an iCloud Drive folder carries the notes to iPhone and iPad. Bear organizes around a sidebar tag tree across the whole library, whereas MiaoYan uses folders as its main structure and indexes `#tags` for search filters, so a library built entirely on nested tag trees still benefits from a folder plan before you move.

## Bear vs MiaoYan at a glance

| Feature | Bear | MiaoYan |
| --- | --- | --- |
| Storage | SQLite database inside app container | Plain `.md`, `.markdown` and `.txt` files in any Finder folder |
| Price | Free local tier; Pro subscription ($3.99/mo or $39.99/yr) for sync & DOCX/PDF export | Free MIT open-source Mac app ([GitHub](https://github.com/tw93/MiaoYan) / Homebrew); [App Store](https://apps.apple.com/app/id6759252269) free to read and try 5 notes, then $12.99 USD (¥88 CNY) once for Mac, iPhone and iPad |
| Sync | CloudKit (Bear Pro required) | Your own iCloud Drive, Nutstore, Dropbox or git folder, with Apple Handoff across Mac, iPhone and iPad |
| Diagrams & math | MathJax math and Mermaid | Bundled offline KaTeX 0.16.47 (`mhchem`) and Mermaid, plus Markmap, PlantUML and `---` PPT slides |
| Import & portability | Export via menu (`.md`, `.textbundle`, `.bear2bk`) | Open any folder directly; native `.bear2bk`, `.textpack` and `.textbundle` import on Mac (V4.19+), plus [browser Markdown cleaner](/tools/notes-to-markdown/) |

## What Bear does well

Bear's own FAQ describes tags as working like hashtags: type `#tag` anywhere in a note, put as many tags on a note as you like, wrap a phrase in pound signs for a multi-word tag (`#vacation plans#`), and nest them with a slash (`#recipes/italian`). Click a tag in the sidebar and you see every note that contains it. That is a different model from folders, because one note can sit under several tags at once.

The editor is built on the CommonMark specification, and its Markdown guide says formatting is displayed while the note stays plain text, with a "Hide Markdown" setting under Settings > General. It runs on Mac and iOS, and Bear Web works in any major browser with the same iCloud credentials.

Sync is a Pro feature. Bear's Pro page lists iCloud sync, note encryption, export to PDF, HTML, DOCX and JPG, themes and OCR search, at $3.99 a month or $39.99 a year with a 7-day trial, as [that page](https://bear.app/faq/features-and-price-of-bear-pro/) read on December 25, 2026. The sync page says Bear syncs through CloudKit, not through files in iCloud Drive.

## How Bear stores your notes

Bear keeps notes in a SQLite database on iOS and macOS. On a Mac it sits at `~/Library/Group Containers/9K33E3U3T4.net.shinyfrog.bear/Application Data/database.sqlite`. Bear's own page says it is safe to access the database for reading only, advises most users not to edit it, and asks anyone who does to make a copy and quit Bear first.

That is the main difference from a folder of files. A Bear note is not a file you can see in Finder or search with `grep`. The notes are still yours, but you get them out through Bear's export, not by copying a file.

## Get your notes out of Bear

The free version of Bear exports to Plain Text, Markdown (`.md`), Text Bundle, Bear Note and RTF. HTML, DOCX, PDF, JPEG and ePub need Pro, but you do not need them for this move.

1. In Bear for Mac, click "Notes" in the sidebar and press ⌘A.
2. Choose File > Export notes… (⇧⌘S) and pick Markdown.
3. Save into a new, empty folder, for example `~/Documents/BearExport`.
4. In Bear > Preferences > General, check "Keep tags during export" before you export if you want tags kept in the files.

Bear's export page does not say how attachments are laid out for each format, so open the folder and check a note with an image before you trust it. If images are missing, export a second time in Text Bundle and compare the two.

## Move them into MiaoYan

MiaoYan reads a folder of `.md`, `.markdown` or `.txt` files, so the import is a folder choice. On Mac (V4.19 and later), File > Import also imports Bear `.bear2bk` backups and `.textbundle` / `.textpack` packages directly while preserving attachments and timestamps; if you also have notes from Notion, Roam or Obsidian to normalize in the browser first, use the [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/).

1. Copy the export folder to where you want the library, for example a `MiaoYan` folder in iCloud Drive.
2. Open Settings with ⌘, and find "Note Location".
3. Click "Change", choose the folder, and click "Restart" when it appears in the row. MiaoYan loads the library at launch.

Sub-folders become sidebar folders. Bear had no folders, so your export is probably one flat list. Make a handful of folders by hand and drag notes in, sorted by the thing that used to be your top-level tag. MiaoYan reads relative image paths from the note's folder and saves its own pasted images as `![name](/i/name.png)` in an `i/` folder there, so open a few notes with images after the move and fix any links that do not resolve. The [Obsidian migration post](/blog/obsidian-alternative-mac/) shows the same kind of cleanup with `rg`.

## How MiaoYan's model differs

MiaoYan treats the folder tree as the only structure. A note lives in exactly one folder, its title is the file name, and nothing is stored outside the files except version snapshots in the app's support folder. Links between notes use `[[Title]]` wikilinks with backlinks, covered in [Wikilinks and backlinks](/blog/wikilinks-and-backlinks/). Bear can link notes too, and its export page mentions an "HTML Links" option that turns wiki links into HTML links, so these are worth checking after export.

For the iPhone and iPad, MiaoYan has no account and no sync service of its own. The apps open the same iCloud Drive folder as the Mac, and iCloud moves the files. [Sync Markdown notes across devices](/blog/sync-markdown-notes-across-devices/) covers the failure cases.

## What Bear does better, and what you lose

- **A sidebar tag tree.** MiaoYan has no tag sidebar. Inline `#recipes` or `#recipes/italian` tags and YAML frontmatter `tags` are indexed so you can filter by `#recipes` or `todo:` in the search bar, while folders remain the sidebar hierarchy.
- **A mobile app built for writing.** Bear has native iPhone and iPad apps, and its FAQ documents iPadOS keyboard shortcuts. MiaoYan's iPhone and iPad app opens a note in a reader first and switches to an editor when you tap the edit button, with side-by-side Split View (`⌘\`) on iPad and hardware keyboard shortcuts such as `⌘T` for a task, `⌘K` for a link, and `⌘]` and `⌘[` to shift lines.
- **Apple Watch.** Bear's FAQ lists a Watch app, and MiaoYan has none. Widgets and Shortcuts are no longer a gap: since 4.11.0 MiaoYan's iPhone and iPad app has Recent Notes widgets for the Home Screen and Lock Screen, a New Note button for the Lock Screen and Control Center, and Shortcuts and Siri actions that create, open, search and append to notes.
- **Export to PDF, DOCX and JPG as Pro features.** MiaoYan exports PDF, HTML and full-note PNG across Mac, iPhone and iPad (plus paged Share as Image cards on iPhone and iPad), described in [Markdown to PDF on Mac](/blog/markdown-to-pdf-mac/), and since version 4.16 it exports Word `.docx` as well.
- **One note, several places.** A note lives in one folder, so it cannot also sit under a second heading.

What you gain is a library that survives any app. Files open in any editor, a backup is a copy of a folder, and there is no Pro tier gating sync, because the sync is whatever you already use for the folder. Both apps render LaTeX math and Mermaid, which [Bear's home page](https://bear.app/) lists too; MiaoYan adds PlantUML and Markmap on the Mac.

## When to stay with Bear

Stay if tags are how you find things, if you capture mostly on an iPhone, or if you like the styled single-pane editor. If you want a folder-based Mac editor, or want to try plain files before deciding, [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/) compares the main options, and [Local-first Markdown notes](/blog/local-first-markdown-notes/) explains why a plain folder is worth the trade. If you are also weighing Ulysses, see [a Ulysses alternative](/blog/ulysses-alternative-mac/).

You can test the move safely: export is non-destructive, so keep Bear installed, export once, open the copy in MiaoYan (free and MIT open source on Mac via [GitHub](https://github.com/tw93/MiaoYan) or `brew install --cask miaoyan`, or download on the [App Store](https://apps.apple.com/app/id6759252269) to try up to 5 notes and unlock Mac, iPhone and iPad permanently for $12.99 USD once with no subscription), and use both for a week.

## FAQ

### Can Bear export all notes to Markdown for free?

Yes. The free version exports to Markdown, plain text, Text Bundle, Bear Note and RTF. Select all notes and use File > Export notes… (⇧⌘S).

### Does MiaoYan support Bear's #tags?

MiaoYan has no sidebar tag tree, though inline `#tag` and `#parent/child` markers are indexed for `#tag` search filters. Folders remain the main sidebar structure, so turn your top-level tags into folders when moving; [tags and folders in Markdown](/blog/markdown-tags-and-folders/) has examples.

### Can I read Bear's database directly?

On a Mac you can open the SQLite file read-only, which Bear says is safe. Export is the supported route, and iOS does not expose the database.

### Will my notes sync to iPhone and iPad after the move?

If the library folder is in iCloud Drive, yes. The MiaoYan apps for iPhone and iPad open the same folder, and iCloud does the syncing.
