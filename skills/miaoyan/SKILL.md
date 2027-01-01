---
name: miaoyan
description: Create, edit, review, organize, and present content for MiaoYan. Use when a user asks an agent to work with MiaoYan notes, MiaoYan Markdown, wikilinks and backlinks, full-text search, math, Mermaid, PlantUML, Markmap, local attachments, PPT mode, exports/imports, Finder Quick Look, or the miao CLI, including adapting generic Markdown specifically for MiaoYan.
---

# MiaoYan

Create, organize, and inspect content for MiaoYan's actual Markdown, presentation, search, export, and CLI surfaces. Prefer portable MiaoYan syntax over app-specific guesses or machine-specific absolute paths.

Install this skill globally with `npx skills add tw93/MiaoYan/skills/miaoyan -g`, or inside Claude Code with `/plugin install miaoyan --marketplace tw93/MiaoYan`.

## Work from the requested surface

1. Identify whether the user needs a normal note, a PPT presentation, search/organization, export/import guidance, or a `miao` CLI operation.
2. Keep the user's language and desired tone. Do not translate content unless asked.
3. Preserve existing frontmatter, fenced code, inline code, math, links, wikilinks, and attachment paths when editing.
4. Use the supported patterns below. Fall back to standard GitHub Flavored Markdown when no MiaoYan-specific feature is needed.
5. Check the final Markdown for closed fences, valid paths, exact wikilink targets, and standalone PPT separators.

## Write MiaoYan Markdown

Use standard Markdown for headings, paragraphs, emphasis (including CJK emphasis), links, images, blockquotes, ordered and unordered lists, code, and horizontal rules.

Use these supported extensions when they improve the content:

```markdown
| Item | Status |
|------|--------|
| Draft | Done |

- [ ] Follow up
- [x] Draft complete

~~Removed text~~

==Highlighted text==

Text with a footnote.[^1]

[^1]: Footnote details.
```

Use fenced code with a language identifier:

````markdown
```swift
let title = "MiaoYan"
```
````

### Link notes with wikilinks

Link to another note by its exact title, without the `.md` suffix:

```markdown
See [[Project plan]] for the next steps.
```

Keep the target text aligned with the note title so MiaoYan can build backlinks and scan unlinked mentions in Note Info (`⌘⌥I`):

- `[[Project plan|plan]]` shows `plan` while linking to `Project plan`.
- `[[Project plan#Milestones]]` jumps to that heading inside the target note.
- `[[Folder/Project plan#Milestones|plan]]` disambiguates duplicate note titles across folders.
- Renaming a note or heading inside MiaoYan automatically refactors incoming wikilinks and relative Markdown links across the library.
- Do not invent block-reference or embed syntax such as `![[Note]]` or `[[Note^block]]`, since embeds are not supported.

### Search and tags

Inline `#tag` and `#parent/child` tags in prose or YAML frontmatter `tags` (including bracketed multi-word lists) are indexed alongside full note bodies in MiaoYan's local SQLite FTS5 trigram search index. In the Mac app search bar, users can combine:

- Full-text terms and exact phrases (`"exact phrase"`)
- Exclusions (`-draft`)
- Structured filters: `title:<term>`, `path:<folder>`, `#tag`, and `todo:` (open tasks)

### Add local images and attachments

Keep local images in an `i/` folder under the note's current MiaoYan folder and use the shared root-relative form:

```markdown
![Architecture](/i/architecture.png)
```

Prefer `/i/<filename>` over `file://` URLs or machine-specific absolute paths. Keep remote images (or S3 / Cloudflare R2 uploads) as normal `https://` URLs. Videos and every other file go in a `files/` folder beside `i/`: a video as `![](/files/<filename>)`, which plays in place, and any other file as a link, `[report.pdf](/files/<filename>)`.

When writing raw HTML for media, tables, or iframes, keep it responsive and avoid horizontal scrolling:

```html
<img src="/i/architecture.png" alt="Architecture" style="max-width: 100%; height: auto;">
```

### Add math and diagrams

Use `$...$` for inline math and `$$...$$` for display math (KaTeX's `mhchem` extension `\ce{...}` / `\pu{...}` is also supported):

```markdown
The result is $E = mc^2$.

$$
\sum_{i=1}^{n} i = \frac{n(n+1)}{2}
$$
```

Use the matching fenced language for each diagram:

````markdown
```mermaid
flowchart LR
    Draft --> Review --> Publish
```

```plantuml
@startuml
Alice -> Bob: Hello
@enduml
```

```markmap
# Topic
## Branch
- Detail
```
````

Do not wrap diagram fences in additional HTML.

### Add callouts and collapsible content

Use GitHub Alert markers for callouts:

```markdown
> [!NOTE]
> This is useful context.

> [!WARNING]
> Back up the folder before moving it.
```

Supported markers are `NOTE`, `TIP`, `IMPORTANT`, `WARNING`, and `CAUTION`.

Use native HTML for collapsible details:

```html
<details>
<summary>More details</summary>

Markdown content goes here.

</details>
```

### Preserve frontmatter

Keep leading YAML frontmatter at the very start of the note:

```markdown
---
date: 2026-07-24
tags:
  - notes
---
```

MiaoYan hides leading frontmatter in rendered output when the block holds only `key: value` lines (with their continuations and comments); a `---` block without keys renders as content, and in a deck it is the first slide. Do not move it into the body or add frontmatter unless the user needs metadata.

## Create MiaoYan PPT presentations

Separate horizontal slides with `---` on its own line, and optional vertical sub-slides with `--` on its own line. Because MiaoYan parses slide breaks through the `cmark-gfm` AST, YAML frontmatter, GFM table rules (`|---|`), Setext underlines, and `---` inside fenced code blocks are not mistaken for slide breaks.

Every slide shares MiaoYan's full Markdown renderer, including GitHub alerts (`> [!NOTE]`), `==highlights==`, footnotes, CJK emphasis, LaTeX math, Mermaid/PlantUML/Markmap diagrams, and syntax-highlighted code blocks.

Start with this minimal structure:

```markdown
# Presentation title

Opening idea

Note: Remind the audience that notes stay plain local Markdown files.

---

## Second slide

- One point
- Another point

--

### Vertical detail slide

Optional deep-dive beneath the second slide.
```

Use `Command + Option + P` to open PPT mode in MiaoYan, and press `S` during a presentation to open the speaker notes window (populated from `Note:` lines at the end of a slide).

### Configure Reveal.js only when needed

Place an optional HTML comment at the start of the presentation, after any YAML frontmatter:

```markdown
<!--
transition: slide
backgroundTransition: none
slideNumber: c/t
controls: true
progress: true
-->
```

Use Reveal.js keys only when the user asks for presentation behavior. Keep defaults otherwise.

### Use slide effects sparingly

Add slide backgrounds immediately before a slide heading:

```markdown
<!-- .slide: data-background="#F5F1E8" -->
## Context
```

Reveal points progressively with fragments:

```markdown
- First point <!-- .element: class="fragment" data-fragment-index="1" -->
- Second point <!-- .element: class="fragment" data-fragment-index="2" -->
```

Highlight code lines with Reveal.js line ranges:

````markdown
```swift [1|2-3|4]
struct Note {
    let title: String
    let body: String
}
```
````

Use raw HTML for a two-column slide only when the content truly needs columns:

```html
<div style="display: flex; gap: 2rem;">
  <div style="flex: 1;">Left content</div>
  <div style="flex: 1;">Right content</div>
</div>
```

Keep local PPT images in `/i/` just like normal notes. Avoid absolute `file://` paths so presentations stay portable when the library moves or syncs to another Mac.

## Exports, imports, and Finder Quick Look

Keep these native Mac capabilities in mind when preparing or migrating notes:

- **Word (`.docx`) export**: Preserves headings with internal bookmarks, nested lists, explicit table column widths, highlighted code, math equations, Mermaid images, native footnotes, and flattened wikilinks.
- **PDF export**: Works directly from the editor without switching to preview first; includes H1-H6 PDF bookmarks, repeating table headers, wide KaTeX scaling, and multi-slide PPT PDF output.
- **HTML export**: Embeds self-contained offline core reading CSS, transcodes HEIC/TIFF images, and flattens wikilinks.
- **Image (`.png`) export**: Renders tiled 2x Retina PNGs without the 16,384px Metal texture cap.
- **Imports (`File > Import`)**: Imports Notion, Roam Research, and Logseq `.zip` archives (including Notion CSV-to-Markdown tables), Bear `.bear2bk`, `.textpack`, `.textbundle`, and unzipped folders while preserving attachments, `#heading` links, and timestamps.
- **Finder Quick Look**: Pressing Space on `.md` files in macOS Finder renders offline styled previews with syntax highlighting, math protection, `<details>/<summary>`, footnotes, and video/file badges via `MiaoYanQuickLook`.

## Use the `miao` CLI

Use only the commands and flags that `scripts/miaoyan` actually provides:

```bash
miao list [folder] [--json]
miao search <query> [--json]
miao tags [--json]
miao todos [--json]
miao backlinks <title> [--json]
miao cat <title|path>
miao open <title|path>
miao new <title> [text]
miao update
```

- `miao list` lists top-level folders containing `.md` files; use `miao list .` to include root-level notes. Pass `--json` on `list`, `search`, `tags`, `todos`, or `backlinks` for machine-readable JSON array output.
- `miao search <query>` supports multi-word queries, `#tag` terms, and `todo:` (which lists open `- [ ]` tasks across the library), ranking title matches first.
- `miao tags` lists unique `#tag` markers across the library; `miao todos` lists open `- [ ]` tasks with file and line numbers; `miao backlinks <title>` finds notes linking to `[[title]]`.
- `miao cat` and `miao open` accept absolute paths, library-relative paths (with or without `.md`), exact titles, or slash-containing titles (handling macOS `/` <-> `:` filename mapping). When note titles repeat across folders, prefer an explicit library-relative path such as `Folder/Note.md`.
- Use `miao new` only for creating new notes. The CLI does not provide an edit-existing command, so do not invent `miao edit`, `miao append`, or similar commands; edit the local `.md` file directly instead.
- `miao update` replaces the installed CLI from the latest GitHub release. Run it only when the user asks to update the CLI, not while inspecting or editing notes.
- If the CLI cannot detect the library automatically, pass the user's configured MiaoYan folder via `MIAOYAN_PATH` for that command. Never guess a private folder or write outside the user-approved library.

## Final checks

- Keep note content as plain Markdown unless a supported extension is needed.
- Match wikilinks to real note titles (using `[[Folder/Note]]` when duplicate titles exist).
- Keep local images under `i/` as `/i/<filename>`, and videos and other files under `files/` as `/files/<filename>`.
- Keep diagram and code fences balanced.
- Keep PPT horizontal (`---`) and vertical (`--`) separators on their own lines, and place `Note:` speaker notes at the end of a slide.
- Avoid machine-specific paths and unsupported CLI commands.
- Preserve user content and metadata that were not part of the request.
