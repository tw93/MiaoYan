Use `**bold**`, `*italic*` and `~~strikethrough~~`. Asterisks also work inside words, underscores do not, and strikethrough is a GitHub Flavored Markdown extension rather than core CommonMark. When emphasis fails and you see literal asterisks, the cause is nearly always the character touching the delimiter: a `**` that opens next to punctuation or closes right after it has to be separated from the neighbouring text by a space or more punctuation. That bites hardest in Chinese text, such as `**注意：**这样不行`. MiaoYan has Bold, Italic and Strikethrough in the Format menu, and you can fall back to `<b>` and `<del>` tags when the rules get in the way.

## Asterisks, underscores and combinations

```markdown
*italic* or _italic_
**bold** or __bold__
***bold italic***
**bold with *italic* inside**
~~**struck and bold**~~
```

Both characters make the same HTML, `<em>` for one and `<strong>` for two. Three give italic wrapped around bold, and nesting in either order works, so `**_x_**` and `***x***` both render bold italic. A span cannot cross a blank line, so `**bold`, a blank line, then `break**` stays literal. Emphasis also works inside headings, list items, table cells and link text, and around code spans.

The difference is intraword behaviour. `un*frigging*believable` italicizes the middle, but `un_frigging_believable` and `snake_case_name` stay as typed, because CommonMark does not let `_` open or close emphasis inside a word. That protects identifiers such as `snake_case_name`, though a standalone `__init__` still turns into bold init, so put code in backticks. Defaulting to `*` avoids both surprises, since it behaves the same inside words and next to CJK characters.

## Why some emphasis fails

CommonMark decides by looking at the characters on each side of a run of `*` or `_`. In plain words: a run can open emphasis only if what follows is not whitespace, and if what follows is punctuation, what precedes must be whitespace or punctuation. A run can close only if what precedes is not whitespace, and if what precedes is punctuation, what follows must be whitespace or punctuation. The spec calls these [left-flanking and right-flanking runs](https://spec.commonmark.org/0.31.2/#left-flanking-delimiter-run). Underscore adds the intraword rule on top.

These were run through cmark-gfm 0.29.0.gfm.3, the version bundled with MiaoYan, with its five extensions on:

| Source | Result |
| --- | --- |
| `这是**加粗**文字` | bold works, CJK letters count as ordinary text |
| `**加粗**，逗号` and `**加粗**。` | works, the closing `**` follows a letter |
| `**注意：**这样不行` | fails, literal asterisks |
| `中文**（括号）**继续` | fails |
| `句子**“引号”**后面` | fails |
| `**bold.**Next` | fails, same cause in ASCII |
| `这是_斜体_文字` | fails, `_` is blocked inside a word |
| `这是*斜体*文字` | works |

The failing rows share one shape: punctuation on the inside of the delimiter, an ordinary character on the outside. Full-width punctuation such as `：`, `“` and `（` counts as punctuation, and Chinese has no spaces to satisfy the rule. Three fixes worked in the same runs: move the punctuation outside, `**注意**：这样可以`; put a space or more punctuation beside the delimiter, `**注意：** 这样可以` or `（**括号**）继续`; or use `<strong>` tags. In the preview, emphasis on Chinese, Japanese or Korean text stays upright, since those faces draw no italic, and only Latin emphasis slants.

One more thing is engine-dependent. [The CommonMark 0.31.2 spec](https://spec.commonmark.org/0.31.2/#unicode-punctuation-character) counts symbols such as `¥` as punctuation, while MiaoYan's cmark-gfm build still bolds `价格**¥100**元`. A note that renders in MiaoYan can therefore break in a parser that follows the 0.31 rule, so test the place it will be published. MiaoYan's editor pane also tints bold and italic with its own regular expressions, not cmark, and that pattern only checks for non-space characters inside the marks, so a span like `**注意：**这样` is tinted as bold in the editor while the preview shows asterisks. Judge by the preview.

## Strikethrough

`~~text~~` is a GFM extension, and MiaoYan enables it. [The GFM spec](https://github.github.com/gfm/#strikethrough-extension-) says one or two tildes work, and GitHub's docs list `~~ ~~` or `~ ~`. MiaoYan takes only the two-tilde form since V4.17.0, so `~one~` shows as typed, and so do unequal counts such as `~~a~` and three tildes mid-line.

The single tilde is a trap for Chinese and technical text wherever a renderer accepts it. There, `3~5 天，6~10 天` becomes `3`, then a struck-through "5 天，6", then `10 天`. MiaoYan did the same before V4.17.0 and now shows the range as typed. Pairs like `~5` and `~10` with a space before them are safe, and `~/Documents` stays literal. For a note that will also be read elsewhere, write `3-5`, use the full-width `～`, or escape with `\~`; the [escape characters](/blog/markdown-escape-characters/) article has the rest of the list. For deliberate strikethrough, two tildes work everywhere the extension does.

Strikethrough is not in the CommonMark spec. A parser without the extension prints the tildes, and the [CommonMark vs GFM](/blog/commonmark-vs-gfm/) article lists what else differs. If the text will reach such a renderer, `<del>` or `<s>` is the safer choice.

## The menu and shortcuts in MiaoYan

The Format menu (in Chinese, 格式) holds these items:

| Menu item | Chinese label | Shortcut | Inserts |
| --- | --- | --- | --- |
| Bold | 粗体 | `⌘B` | `**text**` |
| Italic | 斜体 | `⌘I` | `*text*` |
| Strikethrough | 删除线 | `⌘⇧X` | `~~text~~` |

With text selected, the command wraps it and keeps the words selected, and a second press takes the marks off again. With nothing selected it inserts an empty pair and puts the cursor between the marks. The commands need the editor focused and do nothing in preview mode. The same menu has Underline, which writes `<u>text</u>`, because Markdown has no underline syntax. See the [cheat sheet](/blog/markdown-cheat-sheet/) for how the rest of the syntax maps.

## When to use HTML

The preview renders raw HTML, so `<b>`, `<strong>`, `<del>` and `<s>` all work. Reach for them when a delimiter sits against punctuation or CJK text and you cannot add a space. Markdown inside inline tags is still parsed, so `<b>*x*</b>` gives bold wrapped around italic.

Keep the tag on the same line as its text. A tag alone on a line starts an HTML block, and the lines inside it are not parsed as Markdown. The trade-off is portability in the other direction: a renderer that strips raw HTML drops the tags, which can leave plain text where you wanted emphasis.

## Checking the result

Open the preview and look for literal `*`, `_` or `~`. Then check in order: whitespace just inside the delimiter, punctuation touching the delimiter with a letter on the other side, an underscore in the middle of a word, unequal tilde counts, and a blank line between the opening and closing marks. If a character is still being read as syntax, escape it with a backslash.

To catch the closing-side failure across a folder before you publish, search for a `**` that has punctuation on its inside and a letter on its outside:

```bash
grep -rnE '[：；，。！？、）」』”.,:;!?)]\*\*[^[:space:]*：；，。！？、）」』”.,:;!?)]' --include='*.md' .
```

Run on the failing and working examples in the table above plus `**注意**：这样可以`, `**注意：** 这样可以` and `（**括号**）继续`, it listed exactly the four lines cmark-gfm left as literal asterisks. It does not see the opening side, so a line it misses can still fail. To tidy mixed Chinese-English spacing and punctuation before checking emphasis, run the draft through the browser [Chinese Typography Cleaner](/tools/chinese-typography-cleaner/); to practice emphasis and core Markdown syntax step by step, try [Learn Markdown](/learn/).

## FAQ

### Is bold two asterisks or two underscores?

Both are valid. Asterisks are safer, since underscores do nothing inside words and next to Chinese text.

### Why does my bold show asterisks next to Chinese punctuation?

The closing `**` follows punctuation and precedes a letter, so it cannot close. Move the punctuation outside, add a space, or use `<strong>`.

### Does GitHub support single-tilde strikethrough?

Its documentation lists `~~text~~` and `~text~`, and the GFM spec says one or two tildes.
