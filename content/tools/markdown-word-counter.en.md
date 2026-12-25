## How it counts

Paste Markdown or open a local `.md` file on the left and the summary on the right updates as you type. Word counting uses the exact rule MiaoYan uses across Mac, iPhone and iPad: each Chinese, Japanese or Korean character counts as one word, and each continuous run of Latin letters or digits counts as one word.

By default, YAML frontmatter and fenced code blocks are excluded so metadata and code snippets do not inflate your article length. You can toggle Ignore frontmatter, Ignore code blocks or Strip Markdown syntax at any time, and click any item in the heading outline to jump straight to that line in the editor.

## Why different tools show different counts

| Tool | Rule on mixed CJK + English text | Common surprise |
| --- | --- | --- |
| This counter & MiaoYan | 1 per CJK char + 1 per Latin/digit run | Matches Chinese and English writing norms |
| `wc -w` in Terminal | Splits strictly on whitespace | Counts an entire Chinese paragraph as 1 word |
| Raw character count | Counts every letter, space and symbol | Inflates English words by 5 to 6x |

The file opener accepts UTF-8 Markdown or plain text files and falls back to GB18030 decoding for legacy Chinese `.txt` exports. Headings from `#` to `####` appear in the clickable outline so you can audit article structure alongside word count.

Useful companions when preparing a draft for publication: [Chinese Typography Cleaner](/tools/chinese-typography-cleaner/), [Markdown Diff](/tools/markdown-diff/) and [Markdown for academic writing](/blog/markdown-for-academic-writing/).

## FAQ

### How are Chinese and English mixed documents counted?

Each CJK character counts as one word and each English word or number counts as one word, matching MiaoYan's built-in counter and avoiding the over-counting caused by counting every character or under-counting caused by splitting only on spaces.

### How are reading time and speaking time calculated?

Reading time uses 300 words per minute (matching MiaoYan on Mac and iOS) and speaking time uses 180 words per minute, rounded up to the nearest minute once there is text.

### Why ignore code blocks and frontmatter by default?

Technical posts often include YAML metadata and long code examples. Keeping them out by default gives you the real prose word count; turn either switch off to include everything in the file.

### Does my text leave the browser?

No. Counting, outline parsing and file reading all happen locally in your browser, and your last draft stays in browser storage.
