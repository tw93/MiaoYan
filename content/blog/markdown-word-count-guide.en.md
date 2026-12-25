Ask three tools how many words are in the same Markdown note and you will often get three different numbers. Command-line `wc -w` splits strictly on spaces and miscounts Chinese, Japanese and Korean paragraphs. Raw character counters inflate English words fivefold. Editors that include YAML frontmatter or fenced code blocks exaggerate article length.

To get a reliable count for mixed-language Markdown writing, separate the body from metadata first, then count each CJK character as one word and each continuous run of letters or digits as one word.

## Why tools disagree on the exact same note

Take this short mixed-language draft:

```markdown
---
title: Draft
tags: [swift, notes]
---

用 Markdown 写 Swift 笔记真清爽
```

| Tool or rule | Result | Why |
| --- | --- | --- |
| MiaoYan & [Markdown Word Counter](/tools/markdown-word-counter/) | **9 words** | Strips YAML frontmatter, counts 7 CJK characters + 2 English words (`Markdown`, `Swift`) |
| `wc -w` (body only) | **5 words** | Splits only on spaces, so `笔记真清爽` counts as a single word |
| `wc -w` (whole file) | **9 words** (by coincidence) | Includes `---`, `title:`, `Draft`, `tags:`, `[swift,`, `notes]`, `---` |
| Character count (no spaces) | **17 chars** | Counts each letter of `Markdown` (8) and `Swift` (5) separately |

Because YAML keys and punctuation happen to match the real count on tiny examples, checking a real technical post with 40 lines of frontmatter and code quickly exposes the gap.

## The exact counting rule in MiaoYan

The Mac, iPhone and iPad apps share one implementation in `Packages/MiaoYanCore/Sources/MiaoYanCore/NoteStatistics.swift`, and the browser [Markdown Word Counter](/tools/markdown-word-counter/) runs the same rule:

1. **Strip leading YAML frontmatter** via `Frontmatter.body(of:)` so keys like `title:` and `date:` do not inflate the count.
2. **Count each CJK scalar as 1 word** across the Unicode ranges for Hiragana/Katakana (`0x3040..0x30FF`), CJK Extension A (`0x3400..0x4DBF`), CJK Unified Ideographs (`0x4E00..0x9FFF`), Hangul syllables (`0xAC00..0xD7AF`), CJK Compatibility Ideographs (`0xF900..0xFAFF`), and Extension B–F (`0x20000..0x2FA1F`).
3. **Count each contiguous alphanumeric run as 1 word**, keeping internal apostrophes (`'` and `’`) so `don't` counts as one word rather than two.
4. **Ignore punctuation and whitespace** when counting words, while tracking non-newline characters separately.
5. **Estimate reading time at 300 words per minute** (`max(1, (words + 299) / 300)` when non-empty). The browser tool also estimates speaking time at 180 words per minute for talks and scripts.

## How to handle code blocks and Markdown syntax

There is no single right answer for fenced code blocks:

- **Prose articles, essays and newsletters:** Exclude fenced code blocks and YAML frontmatter so readers get accurate reading time and publishers get true prose length.
- **Technical documentation or submission caps:** Toggle **Ignore code blocks** off if your publisher counts every line, or turn **Strip Markdown syntax** on to keep URLs and heading hashes out of the total.

You can switch all three toggles live in the [Markdown Word Counter](/tools/markdown-word-counter/) and jump between headings from its `H1`–`H4` outline.

## Checking counts from the Terminal

For quick English-only checks on a plain file, `wc -w` works fine. For mixed Chinese and English drafts on macOS, a short Python command gives you the same CJK-plus-Latin count right in Terminal:

```bash
python3 - <<'EOF'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
text = re.sub(r"\A---\r?\n.*?\r?\n---(?:\r?\n|\Z)", "", text, flags=re.S)
text = re.sub(r"```.*?```", "", text, flags=re.S)
cjk = re.findall(r"[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uac00-\ud7af]", text)
latin = re.findall(r"[A-Za-z0-9]+(?:['’][A-Za-z0-9]+)*", text)
print(f"words={len(cjk)+len(latin)} (cjk={len(cjk)}, latin={len(latin)})")
EOF
```

For academic manuscripts that also strip citations and Pandoc markup, Pandoc offers its own `wordcount.lua` filter; see [Markdown for academic writing](/blog/markdown-for-academic-writing/) and [Markdown front matter](/blog/markdown-front-matter/).

## FAQ

### Why does `wc -w` undercount Chinese Markdown notes?

`wc -w` only counts whitespace-separated tokens. Because Chinese sentences have no spaces between words, an entire Chinese paragraph without spaces counts as 1 word.

### Should YAML frontmatter count toward article word count?

No for published prose, reading time or editorial limits. MiaoYan strips leading `--- ... ---` YAML blocks automatically before counting words, characters and paragraphs.

### How does MiaoYan calculate reading time?

MiaoYan divides the word count by 300 words per minute and rounds up to whole minutes (`max(1, (words + 299) / 300)` whenever the note is non-empty). The web [Markdown Word Counter](/tools/markdown-word-counter/) also shows speaking time at 180 words per minute.

### Does the word counter work on legacy GB18030 Chinese `.txt` files?

Yes. The browser [Markdown Word Counter](/tools/markdown-word-counter/) opens UTF-8 Markdown files and falls back to `gb18030` decoding when needed.
