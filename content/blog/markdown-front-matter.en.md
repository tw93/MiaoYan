Front matter is a block of metadata at the very top of a Markdown file, fenced by two `---` lines and written in YAML, so a static site generator can read the title, date and tags before it renders the body. Put it on the first line with nothing above it, close it with a `---` line of its own, and quote values that contain a colon. MiaoYan hides a block like this in the preview and in exports, but only when the file starts with `---`, the block ends with another `---` and the lines between look like YAML; TOML front matter written with `+++` is not recognized.

## The syntax

```markdown
---
title: Markdown front matter
date: 2026-10-19
tags: [markdown, notes]
draft: false
---

The note starts here.
```

The opening `---` must be the first line. The keys are plain YAML, so lists can be written inline as above or as `- item` lines, and a value with a colon, such as `title: "Note: a test"`, needs quotes. [Jekyll's documentation](https://jekyllrb.com/docs/front-matter/) describes the same shape, a set of valid YAML between triple-dashed lines, and notes that a file with an empty pair of dashes is still processed by Jekyll. It also warns that a UTF-8 byte order mark at the start of the file breaks things, which is one reason a file that looks correct can fail.

Pandoc is slightly more flexible. [Its manual](https://pandoc.org/MANUAL.html#extension-yaml_metadata_block) says a YAML metadata block is delimited by `---` at the top and either `---` or `...` at the bottom, that the opening line must not be followed by a blank line, and that the block can appear later in the document if a blank line precedes it.

## Keys that generators use

There is no universal key list, because each generator defines its own.

| Generator | Format | Keys its docs name |
| --- | --- | --- |
| Hugo | YAML with `---`, TOML with `+++`, or JSON | `title`, `date`, `draft`, `weight`, `description`, and taxonomies such as `tags` |
| Jekyll | YAML between triple dashes | `layout`, `title`, `date`, `published` |
| Astro | YAML, or TOML | custom properties such as a title, description and tags |

[Hugo's documentation](https://gohugo.io/content-management/front-matter/) says it determines the format by looking at the delimiters, so `+++` means TOML, and it lists `date`, `draft`, `title` and `weight` as the most common fields. Jekyll uses `layout` and `title` in its basic example, `date` as a post variable, and `published: false` to keep a post out of the generated site. Astro's Markdown guide says front matter defines custom properties such as a title, description and tags, which your own components then read.

TOML front matter looks like this:

```markdown
+++
title = "Markdown front matter"
date = 2026-10-19
tags = ["markdown", "notes"]
+++
```

Hugo reads each file's delimiters to pick the parser. A tool that only knows the `---` form shows a `+++` block as ordinary text, and MiaoYan is one of them.

## How GitHub shows it

GitHub announced on its blog in 2013 (the post was updated in 2019) that it renders the YAML metadata at the top of a document as a horizontal table, for easier reading, aimed at the metadata that Jekyll sites on GitHub Pages depend on. The post says this applies to every prose document GitHub supports, not only Markdown. GitHub's writing and formatting docs do not cover front matter, so that announcement is the reference.

## How MiaoYan treats it

The rule lives in `Frontmatter.body` in `MiaoYanCore`, which `Note.cleanMetaData` in `Business/Note.swift` calls. The note is treated as having front matter only if its text begins with `---` followed by a newline, or `---` and a Windows line ending. The code then looks for the next line that starts with `---`, and if that line stands alone and the block between looks like YAML, everything up to and including it is dropped. The result is used for the preview, for HTML export and PDF export, which are built on the preview, and for the word count. The editor still shows the raw text, so you keep editing the metadata normally.

The same function has tests in `NoteFrontmatterTests`, which pin the edge cases:

- A leading block of `key: value` lines is hidden, with or without a `title:` key.
- A file with no closing fence is left untouched and shows everything.
- A closing line of `----` is not a fence, so the whole note is shown, metadata included.
- A file that is only front matter produces an empty preview.
- Three dashes in the middle of a note stay an ordinary horizontal rule.

MiaoYan does not read the keys. It only checks that the block looks like YAML, so a file that merely has two `---` lines around some text keeps that text in the preview. There is no YAML validation either: a typo that breaks Jekyll will not show up in MiaoYan.

## Slide mode and the `---` separator

In slide mode `---` is also the slide separator. The front matter is removed before the text reaches the slide renderer, so a block at the top does not become a slide. A deck that opens with a `---` line meant as a separator keeps its first slide, because the text between the two lines is not YAML. Keep metadata in one clean block of `key: value` lines. The separators themselves are covered in [Markdown to slides](/blog/markdown-to-slides/).

## When it does not work

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Metadata shows in preview | Blank line/space before `---`, closing line is `----` or `...`, or `+++` TOML delimiters | Start line 1 with `---` and close with exact `---` |
| First key turns into a large heading | Unrecognized block followed by `---` becomes a CommonMark setext heading | Fix the opening/closing `---` lines or add a blank line |
| Static site generator ignores the file | UTF-8 BOM at byte 0 or an unquoted colon inside a value | Save as UTF-8 without BOM and quote values with `:` |
| Body text vanishes in MiaoYan | Two `---` lines at line 1 wrap lines that all look like `key: value` | Use `***` for a top divider or put a heading first |

If you want to verify how word count handles front matter before publishing, paste the file into the [Markdown Word Counter](/tools/markdown-word-counter/).

For notes that you also publish elsewhere, see [Markdown cheat sheet](/blog/markdown-cheat-sheet/) for what each renderer adds beyond CommonMark.

## FAQ

### Is front matter part of Markdown?

No. CommonMark does not define it. It is a convention of static site generators and some editors, which strip it before they render the body.

### Can I use `---` as a divider at the top of a note?

Use `***` or put a title first. A note that starts with `---` and has `key: value` lines up to another `---` line is read as front matter in MiaoYan.

### Does GitHub show front matter in a README?

GitHub's 2013 announcement says YAML metadata at the top of a document is shown as a table. Its writing and formatting docs do not mention front matter.
