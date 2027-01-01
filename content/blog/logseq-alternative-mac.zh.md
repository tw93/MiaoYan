如果你在 Mac 上用 Logseq 是看中本地 Markdown 文件和双链，但日常写作时觉得全篇圆点大纲、满屏 `id::` 和 `collapsed::` 块属性或者新版的数据库化转型比你需要的更重，妙言是一个更轻的原生苹果生态替代品。它直接打开普通 `.md` 文件夹，自带 `[[双链]]` 实时补全、反向链接、`#标签` 与 `todo:` 筛选、版本历史，以及 Word、PDF、HTML 和 PPT 导出。它不是块级大纲，刻意不做块引用、Datalog 查询、闪卡和 PDF 批注。

## 为什么部分 Logseq 用户会想换更轻的工具

Logseq 作为开源、本地优先的 Roam 替代品口碑一直不错，但真正拿来长期写文档时，有三个问题很常见：

- **大纲语法混进纯文本文件。** 每段话都带缩进圆点，还经常夹着 `id::`、`collapsed::` 这类内部属性行，放到别的编辑器、GitHub 或静态博客里时，往往得先洗一遍格式。
- **对数据库化转型的顾虑。** Logseq 为了性能和同步在推进[数据库图谱架构](https://github.com/logseq/logseq)；不少当初专门为了“打开访达就是干净 `.md` 文件”而来的人，更希望工具一直只读写纯文本 Markdown。
- **Electron 和原生应用的差别。** 如果你主力设备本来就是 Mac、iPhone 和 iPad，原生 Swift 应用不用自带一套浏览器内核，也能直接接上 iCloud 云盘、访达空格快速预览和跨设备接力。

## 从 Logseq 搬进妙言，哪些能直接保留

- **本地 `.md` 文件夹。** 把 `pages/` 和 `journals/` 放进本地目录或 iCloud 云盘，妙言直接读取。见 [本地优先的 Markdown 笔记](/zh/blog/local-first-markdown-notes/)。
- **双链与反向链接。** 支持 `[[标题]]`、`[[标题|别名]]`、`[[标题#小节]]`、输入 `[[` 实时补全、妙言内改名自动同步入链，按 `⌘⌥I` 打开文档信息就能点开反向链接跳转。见 [Markdown 笔记里的 Wikilink 与反向链接](/zh/blog/wikilinks-and-backlinks/)。
- **搜索与任务管理。** 支持全文搜索、`#标签` 筛选同时索引正文与 YAML `tags:`，以及 `todo:` 过滤未完成复选框。
- **内置渲染与导出。** 按 `⌘\` 左右分栏实时预览，支持 KaTeX 数学与化学公式、Mermaid / PlantUML / Markmap 导图、按 `⌥⌘P` 进入 PPT 模式，以及直接导出 `.docx` 格式 Word、PDF、HTML 和长图。
- **Mac、iPhone 与 iPad 三端原生。** Mac 版在 GitHub 上 MIT 开源免费，App Store 一次买断覆盖三端，直接走 iCloud 同步，不收额外同步订阅费。

## 哪些功能会留在 Logseq

切换前确认一下你是否离不开这些能力：

- **块级大纲与 `((块ID))` 引用。** 妙言以文章文档为单位编辑，不做块级图谱。
- **查询语句 `{{query ...}}` 与多态任务 `LATER`、`NOW`、`WAITING`。** 妙言采用标准 Markdown `- [ ]` / `- [x]` 任务框与 `todo:` 搜索。
- **内置 PDF 批注与间隔重复闪卡。** 妙言不提供。
- **插件市场与 Windows / Linux 桌面端。** 妙言专注苹果生态，不做插件系统。

如果你每天都在用 Logseq 做论文 PDF 批注、闪卡复习或复杂查询，留在 Logseq 最合适；如果平时主要就是写文档、整理笔记和做轻量双链，妙言会干净顺手得多。

## 如何把 Logseq 目录迁进妙言

1. **先在访达里复制一份副本。** 在副本上操作，原图谱完全不动。
2. **清理 Logseq 专有语法。** 这一步不是必须，但洗一遍会干净很多。在 Mac 上把图谱副本里的 `pages/`、`journals/` 和 `assets/` 打包成 `.zip`，点妙言文件菜单里的导入选它，笔记里有 `id::`、`collapsed::` 这类 Logseq 属性时，导入就会一并清理好，第 4 步也不用做了。不想装应用的话，把单篇 `.md` 或打包后的 `pages/`、`journals/` 压缩包拖进浏览器本地运行的 [Roam / Notion 转标准 Markdown 工具](/zh/tools/notes-to-markdown/)，自动删掉 `id::`、`collapsed::` 属性行，把 `TODO`、`DOING`、`DONE` 转成标准 `- [ ]` / `- [x]`，也能按需把顶层大纲圆点展平成普通段落。
3. **检查日记文件名。** Logseq 默认[用下划线命名日记](https://github.com/logseq/logseq/blob/0.10.15/src/main/frontend/date.cljs)，比如 `2026_12_13.md`，妙言可以直接打开；如果想和标准 ISO 日期统一，改成 `2026-12-13.md` 更清爽，见 [用普通 Markdown 文件写每日笔记](/zh/blog/daily-notes-markdown/)。
4. **把妙言指向新文件夹。** 按 `⌘,` 打开设置，点笔记位置旁的更改选中副本文件夹，重启即可。

## 并排对照

| | Logseq | 妙言 |
| --- | --- | --- |
| 存储方式 | 本地 Markdown/Org 或数据库图谱 | 本地纯文本 `.md` 文件夹 |
| 编辑模式 | 严格块级大纲 | 源码编辑 + 左右分栏预览 |
| 链接与反链 | `[[页面]]`、`((块))`、查询、图谱 | `[[标题]]`、`[[标题\|别名]]`、`[[标题#小节]]`、反向链接 |
| 图表与导出 | 依赖插件，基础导出 | 内置 Mermaid、Markmap、KaTeX，导出 Word、PDF、HTML、PPT |
| 平台与价格 | 全平台，AGPL 开源，Sync 另行订阅 | Mac、iPhone、iPad 原生 Swift 6，Mac 版 MIT 开源免费，App Store ¥88 或美区 $12.99 一次买断 |

### 常见语法迁移对照

| Logseq 写法 | 迁入妙言后 |
| --- | --- |
| `id:: ...`、`collapsed:: true` | 自动清理，正文不再混杂块属性 |
| `- TODO ...` / `- DOING ...` / `- DONE ...` | 转为 `- [ ] ...` / `- [x] ...`，配合 `todo:` 筛选 |
| `2026_12_13.md` 日记文件名 | 可直接打开，或改为 `2026-12-13.md` |
| `((块 ID))` 引用 | 无自动等价语法，需要时改为 `[[标题#小节]]` |

Logseq 的特性与协议基于 2026 年 12 月核对的公开文档。

Mac 版在 [GitHub](https://github.com/tw93/MiaoYan) 以 MIT 开源免费提供，也支持 `brew install --cask miaoyan`；[App Store](https://apps.apple.com/app/id6759252269) 通用版支持先下载试写 5 篇，¥88、美区 $12.99 一次买断解锁 Mac、iPhone 和 iPad，无订阅。更多纯文件 Mac 编辑器对比，见 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/)。

## 常见问题

### 妙言可以直接打开现有的 Logseq `pages/` 和 `journals/` 吗？

可以。这两个目录里本来就是 `.md` 文件，把妙言指向副本文件夹后侧栏会直接列出来，`.git` 这类隐藏目录会自动跳过，`logseq/` 配置目录不是隐藏的，拷贝副本时别带上就行。

### Logseq 里的 `id::` 和 `collapsed::` 属性行怎么办？

不清理的话会在正文中显示为普通文本。用浏览器本地运行的 [Roam / Notion 转标准 Markdown 工具](/zh/tools/notes-to-markdown/) 可以一次批量删掉这些属性行，同时跳过代码块内容。

### 妙言在 iPhone 和 iPad 上同步要额外付费吗？

不需要单独买同步服务。把笔记目录放在 iCloud 云盘里，Mac、iPhone 和 iPad 打开同一份文件夹，由系统 iCloud 自动同步。

### 能同时用 Logseq 和妙言打开同一个文件夹吗？

纯 Markdown 模式的 Logseq 目录两边都能读，但 Logseq 要求每段正文带大纲圆点。如果决定回到无圆点的纯文档写作，建议在副本上独立迁移到妙言，避免两边格式互相覆盖。
