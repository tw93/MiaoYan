同一篇 Markdown 笔记丢进三个工具，算出来的字数往往对不上。终端里的 `wc -w` 只按空格切分，遇到中日韩正文会严重少算；纯字符统计又会把英文单词按字母拆开，虚高五六倍；把 YAML Frontmatter 和代码块也算进去的工具，会让技术文章的阅读时长明显偏长。

想得到贴合实际写作的字数，做法很直接：先剥掉文件顶部的 YAML 元数据，再按「1 个中日韩字符计 1 字 + 1 段连续字母或数字计 1 词」来统计。

## 为什么不同工具对同一篇稿子给出不同数字

看下面这段很短的中英文混排示例：

```markdown
---
title: Draft
tags: [swift, notes]
---

用 Markdown 写 Swift 笔记真清爽
```

| 工具或口径 | 统计结果 | 原因 |
| --- | --- | --- |
| 妙言客户端与 [Markdown 字数统计](/zh/tools/markdown-word-counter/) | **9 字** | 排除 YAML Frontmatter，7 个中文字符 + 2 个英文词（`Markdown`、`Swift`） |
| `wc -w`（仅正文） | **5 词** | 只按空格切分，一整串「笔记真清爽」只算 1 个词 |
| `wc -w`（整份文件） | **9 词**（纯属巧合） | 把 `---`、`title:`、`Draft`、`tags:`、`[swift,`、`notes]`、`---` 都当成了词 |
| 不含空格字符数 | **17 字符** | 把 `Markdown`（8 个字母）和 `Swift`（5 个字母）逐字母拆分 |

一旦遇到带几十行元数据和代码的技术长文，不同口径之间的差距会非常明显。

## 妙言客户端和网页工具用的精确口径

Mac、iPhone 和 iPad 三端共享 `Packages/MiaoYanCore/Sources/MiaoYanCore/NoteStatistics.swift` 里的同一套实现，网页端的 [Markdown 字数统计](/zh/tools/markdown-word-counter/) 也是同一条规则：

1. **剥离顶部 YAML Frontmatter**：调用 `Frontmatter.body(of:)`，避免 `title:`、`date:`、`tags:` 干扰字数和阅读时长。
2. **中日韩字符逐字计 1**：覆盖假名（`0x3040..0x30FF`）、CJK 扩展 A（`0x3400..0x4DBF`）、常用汉字（`0x4E00..0x9FFF`）、韩文音节（`0xAC00..0xD7AF`）、兼容汉字（`0xF900..0xFAFF`）和扩展 B 到 F（`0x20000..0x2FA1F`）。
3. **连续字母或数字计 1 词**：保留词内撇号（`'` 和 `’`），所以 `don't` 算 1 个词而不是 2 个。
4. **跳过标点与空白**：字数不计标点；非换行字符数单独统计。
5. **按每分钟 300 字估算阅读时长**：非空时按 `max(1, (words + 299) / 300)` 向上取整。网页工具还额外按每分钟 180 字估算朗读时长，方便写演讲稿或播客逐字稿。

## 代码块和 Markdown 语法符号要不要算

这块没有统一标准，取决于你给谁交稿：

- **博客、随笔、公众号**：默认忽略 YAML Frontmatter 和围栏代码块，拿到的是读者真正要读的正文篇幅和更准的阅读时长。
- **有严格字数限制的技术文档或投稿**：如果对方按源文件总长度算，可以把「忽略代码块」关掉；如果只想保留纯文本并剔除链接地址与井号，可以打开「剥离 Markdown 语法」。

这三个开关在 [Markdown 字数统计](/zh/tools/markdown-word-counter/) 里都可以实时切换，右侧还提供 `H1` 到 `H4` 可点击大纲，方便边查篇幅边审结构。

## 在终端里用一行脚本复核

纯英文文件直接用 `wc -w` 没问题；中英文混排想在终端快速拿到同样口径的数字，可以跑下面这段 Python 脚本：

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

学术论文如果还要过滤引用键和 Pandoc 语法，可以配合 Pandoc 的 `wordcount.lua` 使用，详见 [用 Markdown 做学术写作](/zh/blog/markdown-for-academic-writing/) 与 [Markdown front matter 写法与渲染](/zh/blog/markdown-front-matter/)。

## 常见问题

### 为什么 `wc -w` 统计中文 Markdown 会严重偏少？

`wc -w` 只按空白字符分词，而中文句子之间没有空格，一整段不带空格的中文只会被算成 1 个词。

### YAML Frontmatter 应该算进文章字数吗？

通常不算。妙言在统计字数、字符数、段落和阅读时长之前，会自动去掉文件开头的 `--- ... ---` 元数据块。

### 妙言怎么估算阅读时长？

非空笔记按每分钟 300 字向上取整（`max(1, (words + 299) / 300)`）。网页端 [Markdown 字数统计](/zh/tools/markdown-word-counter/) 另外提供每分钟 180 字的朗读时长估算。

### 旧版 Windows 导出的 GB18030 中文文本能统计吗？

可以。网页端 [Markdown 字数统计](/zh/tools/markdown-word-counter/) 优先按 UTF-8 读取本地文件，遇到旧编码时会自动回退到 `gb18030` 解码。
