If you want to leave Ulysses without giving up a native app across Mac, iPhone, and iPad, export your groups as standard `.md` files and open that folder in an editor built on plain files. MiaoYan reads an ordinary folder in Finder or iCloud Drive, syncs across Apple devices through your own cloud folder, and carries no recurring subscription. You trade Ulysses's scene-gluing book tools and direct blog or ePub publishing for standard GitHub Flavored Markdown, offline math and diagrams, and a one-time App Store purchase (or the free MIT-licensed Mac app).

## What Ulysses does well

Ulysses earned its following among novelists, bloggers, and long-form essayists for three features that folder-based Markdown editors rarely replicate in full:

- **Fluid sheet splitting and gluing.** Ulysses calls documents "sheets" rather than files. You can split a chapter at the cursor with `⇧⌘B` (`Split at Selection`), select several scenes in the sheet list to `Merge Sheets`, or `Glue Sheets` so separate scene drafts read, scroll, and export as one continuous chapter without merging on disk.
- **Writing goals and material sheets.** Opening the Dashboard (`⌘4`) lets you attach word or character targets and deadlines to an individual sheet or a whole group, while marking research notes as Material excludes them from both progress rings and final exports.
- **Styled export and CMS publishing.** Quick Export (`⌘6`) applies downloadable stylesheets to produce print-ready PDFs, `.docx` manuscripts, HTML, and ePub books, and pushes drafts with images, tags, and excerpts straight to WordPress, Ghost, Medium, and Micro.blog.

## Why writers look for an alternative

Three friction points push technical writers and note-takers out of Ulysses:

1. **Subscription lock-out.** Ulysses costs $5.99/month or $39.99/year, plus a student plan (checked on `ulysses.app` on 2026-11-26; confirm current local prices there). Canceling drops the app into read-only mode: you can read and export existing sheets, yet creating or editing stops until you renew.
2. **Proprietary `.ulysses` bundles.** Ulysses's iCloud and On My Mac libraries store hashed `-ulgroup` directories inside `~/Library/Group Containers/X5AZV975AG.com.soulmen.shared/` (or its iCloud container), with each sheet saved as a `.ulysses` bundle holding `Content.xml` and `Media/`. You cannot point `rg`, Git, or another editor at that library.
3. **Markdown XL syntax drift.** Native sheets default to Markdown XL rather than CommonMark or GFM: `::text::` for highlights, `||text||` for deletions, `++comment++` and `%%` for comments, `{text}` for annotations, and `(img)` or `(fn)` tags for images and footnotes. Outside Ulysses, those markers render as literal punctuation.

## Export your Ulysses library to plain Markdown

Even a read-only Ulysses install lets you export everything. Write into a fresh folder so your original library stays untouched.

### Route 1: Copy groups into an External Folder

For nested groups of mostly text sheets, External Folders preserve your folder tree in one drag:

1. Create an empty folder in Finder, such as `~/Documents/UlyssesExport`.
2. Open `Ulysses > Settings > Sidebar` (`⌘,`) and enable `External Folders`.
3. Click `Add Folder…` under External Folders, pick `~/Documents/UlyssesExport`, keep `Read and Write Markdown Files` checked, and choose `.md`.
4. Hold `⌥` (Option) and drag top-level groups from iCloud or On My Mac into `UlyssesExport`. Holding Option copies each group into a Finder subfolder of `.md` files.

### Route 2: Quick Export for sheets with embedded images

Plain `.md` files in an External Folder do not carry embedded local sheet images. For image-heavy groups, select the group, press `⌘6` for Quick Export, pick `Text`, and choose `TextBundle` (or `Markdown`). Each `.textbundle` folder holds `text.md` and an `assets/` directory with every image file intact.

## Clean leftover Markdown XL markers

When Ulysses converts a sheet into an External Folder or exports via `Text > Markdown`, it strips or converts many editorial tags, depending on the export setting. If you copied raw Markdown XL text or kept revision marks, duplicate the folder in Finder (`⌘D`) as a backup and scan with `ripgrep` first:

```bash
cd ~/Documents/UlyssesExport
rg -n --glob '*.md' '(::[^:\n]+::|\|\|[^|\n]+\|\||\+\+[^+\n]+\+\+|^%%)' .
```

On lines that are not Markdown pipe tables (`/^[^|]/`), you can convert `::highlight::` into `==highlight==` (which MiaoYan renders as `<mark>`) and `||deletion||` into GFM `~~strikethrough~~`, while wrapping inline `++comments++` in standard HTML comments:

```bash
find . -name '*.md' -exec sed -i '' -E \
  -e 's/::([^:\n]+)::/==\1==/g' \
  -e '/^[^|]/s/\|\|([^|\n]+)\|\|/~~\1~~/g' \
  -e 's/\+\+([^+\n]+)\+\+/<!-- \1 -->/g' {} +
```

If you exported `.textbundle` packages for image notes, move each `assets/` image into an `i/` folder beside the `.md` file and rewrite `assets/` links to `/i/`, which is the relative path MiaoYan and its iPhone and iPad apps share.

## Open the folder in MiaoYan across Mac, iPhone, and iPad

Once your drafts sit in normal folders, importing into MiaoYan takes thirty seconds:

1. Move the folder where you want it to live long term, such as `iCloud Drive/MiaoYan` for Apple-device sync or `~/Documents/Notes` for a local-only Mac setup.
2. Open MiaoYan on Mac, press `⌘,` for Settings, click `Change` beside `Note Location`, select the folder, and click `Restart` in that row.
3. On iPhone and iPad, install MiaoYan from the App Store; when iCloud Drive is enabled, it opens the same `MiaoYan` folder automatically (or pick any folder in the Files app).

| Feature | Ulysses | MiaoYan |
| --- | --- | --- |
| Pricing | Monthly or annual subscription | Free MIT Mac app on GitHub; one-time App Store purchase for Mac, iPhone, and iPad |
| Default storage | `.ulysses` bundles in app container | Plain `.md` files in any Finder or iCloud Drive folder |
| Markup dialect | Markdown XL (`::`, `||`, `++`, `(img)`) | CommonMark + GFM + `==highlight==`, footnotes, `[[wikilinks]]` |
| Math and diagrams | Not built into Markdown XL preview | Offline KaTeX 0.16.47 (`mhchem`), Mermaid, Markmap, PlantUML |
| Long-form extras | Split/glue sheets, word-count goals | Three-column folders, Info word/reading-time counts, `---` PPT slides |
| Exports | PDF, DOCX, ePub, HTML, CMS push | PDF, HTML, long PNG, PPT PDF, plus web [Markdown to Word](/tools/markdown-to-word/) |

In daily use, MiaoYan keeps the three-column layout (`⌘1` folders, `⌘2` note list) while pairing Markdown source with a synced split preview (`⌘\` on Mac and iPad). Handoff picks up your place across Mac, iPhone, and iPad, pins sync via iCloud, and Note Info lists word, character, paragraph, and reading-time counts alongside clickable `[[Title]]` backlinks. When a publisher wants `.docx`, drop the file into MiaoYan's [Markdown to Word](/tools/markdown-to-word/) tool for native Word headings, tables, and editable equations.

## When to stay with Ulysses

Stay with Ulysses if gluing and splitting scene sheets (`⇧⌘B`) drives how you draft books, if you build ePubs inside your editor, or if direct Ghost and WordPress publishing saves you weekly work. Move to plain `.md` files and MiaoYan if you want an archive readable in Finder without an active subscription, plus native code blocks, Mermaid diagrams, and LaTeX math. Compare other options in [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/), [A Bear alternative for Mac](/blog/bear-alternative-mac/), and [Local-first Markdown notes](/blog/local-first-markdown-notes/).

MiaoYan is a single purchase for Mac, iPhone, and iPad on the [App Store](https://apps.apple.com/app/id6759252269), with the Mac source on [GitHub](https://github.com/tw93/MiaoYan).

## FAQ

### Can I export my notes after my Ulysses subscription expires?

Yes. Expired subscriptions enter read-only mode, keeping Quick Export (`⌘6`) and External Folder copying active.

### Why not just use External Folders inside Ulysses?

Editing External Folders in Ulysses still requires a paid subscription, and `.md` mode disables inline sheet images, `{annotations}`, and sheet backups. Plain `.md` files open directly in non-subscription editors.

### How do Ulysses keywords map to MiaoYan?

Keywords exported as `#hashtags` or YAML front matter `tags` are indexed in MiaoYan, so searching `#topic` filters matching notes across folders.

### Does MiaoYan have typewriter scrolling?

No. Hide the sidebar and note list with `⌘1` and `⌘2` for distraction-free single-column writing, or press `⌘\` for split preview.
