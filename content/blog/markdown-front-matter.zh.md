Front matter 是 Markdown 文件最顶部的一段元数据，用两行 `---` 围起来，内容写成 YAML，这样静态站点生成器在渲染正文之前就能读到标题、日期和标签。它必须放在第一行，上面不能有任何东西，结尾要有独占一行的 `---`，值里带冒号时要加引号。妙言会在预览和导出里隐藏这样的一段，前提是文件以 `---` 开头、用另一行 `---` 收尾，而且中间看起来像 YAML，用 `+++` 写的 TOML front matter 不会被识别。

## 写法

```markdown
---
title: Markdown front matter
date: 2026-10-19
tags: [markdown, notes]
draft: false
---

正文从这里开始。
```

开头的 `---` 必须是第一行。键值就是普通 YAML，列表可以像上面这样写在一行里，也可以逐行写 `- item`，值里有冒号时，比如 `title: "Note: a test"`，要加引号。[Jekyll 的文档](https://jekyllrb.com/docs/front-matter/)描述的也是同一种结构，也就是夹在三条短横线之间的合法 YAML，还说明只写一对空的短横线 Jekyll 同样会处理这个文件。它也提醒文件开头的 UTF-8 字节顺序标记会让它出问题，这也是看起来没错的文件有时会失效的原因。

Pandoc 稍微宽松一些。[它的手册](https://pandoc.org/MANUAL.html#extension-yaml_metadata_block)说 YAML 元数据块以顶部的 `---` 开始，以底部的 `---` 或 `...` 结束，开头那行后面不能紧跟空行，块也可以出现在文档后面，只要前面有一个空行。

## 各个生成器用哪些键

没有通用的键列表，每个生成器各定各的。

| 生成器 | 格式 | 文档里提到的键 |
| --- | --- | --- |
| Hugo | `---` 的 YAML、`+++` 的 TOML，或 JSON | `title`、`date`、`draft`、`weight`、`description`，以及 `tags` 这类分类法 |
| Jekyll | 三条短横线之间的 YAML | `layout`、`title`、`date`、`published` |
| Astro | YAML 或 TOML | 标题、描述、标签这类自定义属性 |

[Hugo 的文档](https://gohugo.io/content-management/front-matter/)说它通过分隔符判断格式，`+++` 就是 TOML，并把 `date`、`draft`、`title`、`weight` 列为最常见的字段。Jekyll 的基础示例里是 `layout` 和 `title`，`date` 是文章变量，用 `published: false` 让文章不出现在生成的站点里。Astro 的 Markdown 指南说 frontmatter 用来定义标题、描述、标签这类自定义属性，再由你自己的组件读取。

TOML 的写法是这样：

```markdown
+++
title = "Markdown front matter"
date = 2026-10-19
tags = ["markdown", "notes"]
+++
```

Hugo 按每个文件的分隔符选解析器，只认 `---` 写法的工具会把 `+++` 块当普通文字显示，妙言就是这样。

## GitHub 怎么显示

GitHub 在 2013 年的博客里宣布（文章 2019 年更新过），会把文档顶部的 YAML 元数据渲染成横向的表格，读起来更方便，针对的正是 GitHub Pages 上 Jekyll 站点依赖的那段元数据。这对所有 GitHub 支持的文档格式都适用，不只是 Markdown。GitHub 的写作与格式文档里没有讲 front matter，能参考的就是这篇公告。

## 妙言怎么处理

规则写在 `MiaoYanCore` 的 `Frontmatter.body` 里，`Business/Note.swift` 的 `Note.cleanMetaData` 调用它。只有文本以 `---` 加换行开头，或者 `---` 加 Windows 换行开头，才会当作有 front matter。之后代码找下一行以 `---` 开头的位置，这一行必须独占一行，而且中间的块看起来像 YAML，才会把这一行及之前的内容全部去掉。结果用于预览、HTML 导出和 PDF 导出（二者建立在预览之上），也用于字数统计。编辑器里仍然显示原文，所以元数据照常编辑。

这个函数在 `NoteFrontmatterTests` 里有测试，固定了几种边界情况：

- 开头由 `key: value` 行组成的块，不管有没有 `title:` 键都会隐藏。
- 没有结尾分隔线的文件原样保留，全部显示。
- 结尾行写成 `----` 不算分隔线，整篇笔记连元数据一起显示。
- 只有 front matter 的文件，预览是空的。
- 笔记中间的三条短横线仍然是普通水平线。

妙言不会读这些键，只检查那一段看起来像不像 YAML，所以一篇笔记顶部恰好有两行 `---` 夹着一些文字，预览里这些文字照样显示。同样没有 YAML 校验，能让 Jekyll 报错的笔误在妙言里看不出来。

## 幻灯片模式和 `---` 分隔符

幻灯片模式里 `---` 同时是分页符。妙言在文本交给幻灯片渲染之前就去掉了 front matter，所以顶部的元数据块不会变成一页。以 `---` 当分隔符开头的幻灯片会保留第一页，因为两行之间的文字不是 YAML。元数据放进一个只有 `key: value` 行的干净块里。分隔符本身的用法见 [Markdown 转幻灯片](/zh/blog/markdown-to-slides/)。

## 没有生效时

| 现象 | 常见原因 | 解决办法 |
| --- | --- | --- |
| 预览里把元数据原样显示出来了 | 第一个 `---` 前有空行或空格、结尾是 `----` 或 `...`，或用了 `+++` | 确保第 1 行就是 `---`，结尾独占一行 `---` |
| 第一个字段变成大标题 | 块没被认成 front matter，紧跟 `---` 的文字在 CommonMark 里成了二级标题 | 修好首尾 `---` 或在上面加空行 |
| 静态站点生成器忽略了文件 | 文件开头带 UTF-8 BOM，或字段值里有未加引号的冒号 | 另存为无 BOM 的 UTF-8，含冒号的值加引号 |
| 正文开头几行突然消失 | 文件顶部两行 `---` 之间每行都像 `key: value`，被妙言当成 YAML | 顶部做分割线改用 `***`，或先写标题 |

发稿前如果想确认 Frontmatter 有没有被算进字数，可以贴进 [Markdown 字数统计](/zh/tools/markdown-word-counter/) 一键核对。

笔记还要发布到别处的话，可以看 [Markdown 语法速查与 GFM 差异](/zh/blog/markdown-cheat-sheet/)，了解各家渲染器在 CommonMark 之外加了什么。

## 常见问题

### Front matter 算 Markdown 的一部分吗？

不算。CommonMark 没有定义它，这是静态站点生成器和部分编辑器的约定，它们会在渲染正文之前把它剥掉。

### 能在笔记开头用 `---` 当分隔线吗？

用 `***`，或者先写一个标题。在妙言里，以 `---` 开头、后面直到另一行 `---` 都是 `key: value` 行的笔记会被当成 front matter。

### GitHub 的 README 会显示 front matter 吗？

GitHub 2013 年的公告说，文档顶部的 YAML 元数据会显示成表格，它的写作与格式文档里没有提到 front matter。
