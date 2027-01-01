If you started using Roam Research for bidirectional links and fast note-taking, and now want local plain-text Markdown files without a $15/month subscription, MiaoYan is a lightweight native Mac, iPhone and iPad alternative. Your notes live as ordinary `.md` files in a folder you choose, with `[[wikilinks]]`, live title completion, clickable backlinks, `#tag` and `todo:` search, version history and Word, PDF, HTML and PPT export. It is not a block-based outliner: it deliberately omits `((id))` block references, graph view, Datalog queries and live multi-player collaboration.

## Why people move off Roam Research

Roam Research popularized daily notes, `[[page links]]`, block-level transclusion and sidebar outlining. Many long-time users still stay for those mechanics. Others leave for four practical reasons:

- **Subscription cost with no free tier.** Roam charges $15/month or $165/year with no free plan, and five-year Believer plans from 2020 began coming up for renewal across 2025 and 2026.
- **Cloud lock-in.** Notes live in Roam's hosted graph database, and uploaded images stay on Roam's Firebase storage. You cannot browse your notes as ordinary files in Finder or point local developer and AI tools like Claude Code, Codex or `ripgrep` directly at a folder on disk.
- **Web app feel on Apple devices.** Roam runs as a web application rather than a native Swift app on macOS and iOS.
- **Outliner overhead for long writing.** Putting every sentence inside a bullet tree works well for quick notes, yet gets in the way when you want to draft an essay, a technical spec or a clean document to share.

## What carries over cleanly to MiaoYan

If your day-to-day Roam usage is mostly writing notes, linking ideas by title, keeping a journal and searching past notes, MiaoYan covers that workflow natively:

- **Plain local `.md` files.** Every note is an ordinary `.md`, `.markdown` or `.txt` file in a folder you choose. Put that folder in iCloud Drive and the iPhone and iPad apps open the same files directly, with Handoff across devices. See [Local-first Markdown notes](/blog/local-first-markdown-notes/).
- **Wikilinks and backlinks.** Typing `[[` opens live title completion across your library. `[[Title]]`, `[[Title|alias]]` and `[[Title#Heading]]` work directly, renaming a note inside MiaoYan rewrites incoming links automatically, and Note Info at `⌘⌥I` lists every clickable backlink. See [Wikilinks and backlinks](/blog/wikilinks-and-backlinks/).
- **Fast search and task filtering.** Full-text search plus `#tag` filtering across both inline `#tag` and YAML front matter `tags:`, and `todo:` for notes with open `- [ ]` tasks.
- **Built-in rendering and publishing.** Split source editor and live preview with `⌘\`, KaTeX math and `\ce` chemistry, Mermaid, PlantUML and Markmap diagrams, `==highlights==`, GitHub callouts, Reveal.js slides with `⌥⌘P`, Finder Quick Look, and export to `.docx` Word, PDF, HTML and image.
- **CLI and AI-agent friendly.** Because your library is just a folder, the `miao` CLI (`list`, `search`, `cat`, `open`, `new`) and any terminal AI assistant can read and search your notes directly.

## What MiaoYan intentionally leaves out

Check these boundaries before switching:

- **No block-based outliner.** MiaoYan is a document editor, not a bullet-tree database.
- **No `((block-id))` block references or embeds.** Links target whole notes with `[[Title]]` or headings with `[[Title#Heading]]`, not individual bullets.
- **No graph view or Datalog queries.** Connections show as clickable backlinks in a list; search relies on full text, `#tag` and `todo:`.
- **No real-time multiplayer collaboration.** MiaoYan is built for personal writing and local files.

If your workflow depends on block transclusion, Discourse Graphs or live team outlining, Logseq, Tana or staying on Roam is the better fit. Move to MiaoYan if you want a quiet native Apple writing app where your notes stay plain portable files.

## How to export and migrate from Roam Research

1. **Export Markdown from Roam.** Click the `•••` menu in the top right of your Roam graph, choose **Export All**, pick **Markdown**, and download the `.zip` archive. Keep a JSON export alongside it as a raw backup.
2. **Clean Roam's proprietary syntax.** Roam exports contain `{{[[TODO]]}}` and `{{[[DONE]]}}`, `#[[multi-word tags]]`, `^^highlights^^`, natural-language date filenames such as `January 2nd, 2026.md` and deeply nested top-level bullets. On the Mac, choose **File > Import** in MiaoYan and pick the `.zip`: it converts all of these and puts the notes in a folder of their own, so you can skip step 4. To clean the files before they reach any app, or to see what still needs work, drop the `.zip` or individual `.md` files into MiaoYan's browser-local [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/): everything runs locally in your browser with zero uploads, renames date files to `YYYY-MM-DD.md`, converts tasks and highlights, and counts any remaining `((block-id))` references or remote Firebase image links.
3. **Save any Roam cloud images before cancelling.** Images uploaded directly into Roam stay on `firebasestorage.googleapis.com`. If the cleaner reports Firebase URLs, download the ones you need into an `i/` folder beside the notes before your Roam subscription ends.
4. **Open the folder in MiaoYan.** Unzip the cleaned folder into your notes location, such as inside iCloud Drive, press `⌘,` in MiaoYan, click **Change** next to **Note Location**, select the folder, and click **Restart**.

For keeping a daily journal convention after moving, see [Daily notes in Markdown](/blog/daily-notes-markdown/).

## Side by side

| | Roam Research | MiaoYan |
| --- | --- | --- |
| Storage | Hosted cloud graph database | Local folder of plain `.md` files |
| Editing model | Strict block-based outliner | Document source editor with split preview |
| Links | Page links, block refs `((id))`, queries | `[[Title]]`, `[[Title\|alias]]`, `[[Title#Heading]]`, backlinks |
| Offline & AI tools | Cloud-first, requires export or API | Local offline files, direct access for `rg`, Git and AI agents |
| Publishing | Markdown/JSON/EDN export | Built-in Word `.docx`, PDF, HTML, image and PPT export |
| Runtime & price | Web app, $15/mo or $165/yr, no free tier | Native Swift 6, free MIT Mac app on GitHub/Homebrew or $12.99 one-time App Store purchase for Mac, iPhone and iPad |

Roam Research's pricing and export notes reflect publicly documented details checked in December 2026; check Roam's site for current terms.

The Mac app is free and MIT open source on [GitHub](https://github.com/tw93/MiaoYan) and via `brew install --cask miaoyan`, and the [App Store](https://apps.apple.com/app/id6759252269) version lets you download to try writing up to 5 notes before unlocking Mac, iPhone and iPad once for $12.99 USD or ¥88 CNY with no subscription. To compare other local Mac Markdown apps side by side, see [Choosing a Markdown editor for Mac](/blog/markdown-editor-for-mac/).

## FAQ

### Can MiaoYan import a Roam Research Markdown export directly?

Yes. On the Mac, choose File > Import and pick the Roam `.zip`; MiaoYan converts the tasks, highlights, tags and dated filenames as it brings the notes in. It also opens any folder of `.md` files directly. If you want cleaned files without the app, running your Roam `.zip` through the browser-local [Roam & Notion to Markdown cleaner](/tools/notes-to-markdown/) first turns `{{[[TODO]]}}` into `- [ ]`, `^^highlight^^` into `==highlight==`, `#[[tags]]` into `[[tags]]` and natural-language daily note filenames into `YYYY-MM-DD.md`.

### Will my Roam images keep working after I cancel Roam?

Images uploaded directly to Roam are hosted on Roam's Firebase storage rather than embedded inside the Markdown export. Download important images into a local `i/` folder beside your notes before ending your subscription.

### Does MiaoYan support Roam's `((block references))` or graph view?

No. MiaoYan links whole notes with `[[Title]]` and sections with `[[Title#Heading]]`, and shows incoming references as a clickable backlinks list in Note Info at `⌘⌥I` instead of a visual graph.

### How much cheaper is MiaoYan than Roam Research?

Roam Research costs $15/month or $165/year with no free tier. MiaoYan's Mac app is free and MIT open source on GitHub, and the App Store version lets you read freely and try up to 5 notes before a single $12.99 USD or ¥88 CNY one-time unlock covering Mac, iPhone and iPad with no recurring subscription.
