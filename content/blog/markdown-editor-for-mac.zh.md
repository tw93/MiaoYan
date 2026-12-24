好用的 Mac Markdown 编辑器，大致就是笔记以普通 `.md` 文件放在你自己指定的文件夹里，写的时候能顺手看到渲染结果，公式和图表这类常用的扩展也能正常显示，其余基本是口味问题。真正要选的是三种风格，Typora 这样的所见即所得，Obsidian 这样靠插件撑起来的笔记库，以及妙言或者带预览窗格的代码编辑器这样左边写源码右边看效果的做法。下面先讲怎么挑，再讲几个常见选项，最后说妙言适合什么、不适合什么。

## 挑编辑器看什么

### 纯文件还是私有存储

Markdown 本身就是纯文本，最稳的用法是每篇笔记就是普通文件夹里的一个 `.md` 文件，可以在访达里直接打开，用 Time Machine 备份，用 `grep` 搜索，哪天想换编辑器也只是换个应用打开同一个文件夹。Obsidian 把笔记存成[纯文本的 Markdown 文件](https://obsidian.md/help/data-storage)，放在它叫 vault 的文件夹里。Bear 存在 [SQLite 数据库](https://bear.app/faq/where-are-bears-notes-located/)里，要拿出来得走它的导出，没法直接打开一个文件夹。这一条决定了以后迁移有多麻烦，建议放在第一位看。

### 所见即所得还是源码加预览

所见即所得编辑器里格式边写边渲染，平时几乎看不到语法符号，[Typora](https://typora.io/) 官网的说法是真正的实时预览，没有单独的预览窗口和模式切换。源码加预览则是一边敲原始 Markdown，一边看渲染后的页面，前者写起来更顺眼，后者能让你清楚看到文件里到底是什么，贴表格、修坏掉的列表、查某个标题为什么没渲染出来的时候尤其有用。更详细的对比放在 [Mac 上的 Typora 替代品](/zh/blog/typora-alternative-mac/) 里。

### 公式和图表

写技术笔记的话主要看三件事，`$...$` 公式能不能渲染，Mermaid 代码块能不能渲染，两者是否依赖网络。Typora 列出了 MathJax、Mermaid、flowchart.js 和时序图。VS Code 的 [Markdown 文档](https://code.visualstudio.com/docs/languages/markdown)写明内置预览用 KaTeX 渲染公式，也能画 `mermaid` 代码块。iA Writer [用 KaTeX 排公式](https://ia.net/writer/support/basics/markdown-guide)，那份指南里没有提到 Mermaid。妙言的 KaTeX 和 Mermaid 文件都打包在应用里。细节见 [Markdown 里写 LaTeX 公式](/zh/blog/latex-math-in-markdown/) 和 [Markdown 里画 Mermaid 图](/zh/blog/mermaid-diagrams-in-markdown/)。

### 同步

Mac 上多数 Markdown 编辑器自己不做同步，只读一个文件夹，文件交给网盘客户端去搬。iCloud 云盘、Dropbox、坚果云，只要能同步文件夹的都行，出了问题也是网盘的问题，能自己去查。也有应用卖自己的同步，比如 [Obsidian Sync](https://obsidian.md/sync) 是端到端加密，版本历史按档位保留 1 个月或 12 个月，Bear 则把 iCloud 同步列在 [Pro 功能](https://bear.app/faq/features-and-price-of-bear-pro/)里。要先想清楚自己要的是应用自带的服务，还是一个文件夹。

### 性能

各家编辑器的速度很难靠官网上的说法来比，启动、内存和打开 2 MB 大文件的数字可以看[六款编辑器的实测](/zh/blog/mac-markdown-editor-benchmark/)，打字顺不顺最好自己试，把手上最大的一篇笔记在每个候选里打开，在中间敲字看是否流畅。

## 主要选项

| 选项 | 怎么用 | 平台和费用 |
|---|---|---|
| [Typora](https://typora.io/) | 单窗格所见即所得，直接读写普通文件，MathJax 公式，Mermaid | macOS、Windows、Linux，[试用 15 天后一次买断](https://store.typora.io/) |
| [Obsidian](https://obsidian.md/) | 本地 `.md` 组成的笔记库，靠双链和大量插件 | macOS、Windows、Linux、iOS、Android，闭源，[个人和商用都免费](https://obsidian.md/license)，Sync 另付费 |
| [iA Writer](https://ia.net/writer) | 纯文本加预览切换，专注模式，KaTeX 公式，指南里没有 Mermaid | macOS、Windows、iPhone、iPad，[按平台买断](https://ia.net/writer/pricing) |
| [Bear](https://bear.app/) | 带样式的 Markdown，存在 SQLite 数据库，MathJax 公式，Mermaid | Mac、iPhone、iPad，iCloud 同步要 [Pro 订阅](https://bear.app/faq/features-and-price-of-bear-pro/) |
| [Zettlr](https://www.zettlr.com/) | 普通文件夹，渲染程度可调，能插引文，公式和 Mermaid | macOS 13+、Windows、Linux，免费，[GPL-3.0](https://github.com/Zettlr/Zettlr) |
| [MarkText](https://github.com/marktext/marktext) | 所见即所得加源码模式，直接读写普通文件，KaTeX 公式，Mermaid | macOS 13+、Windows、Linux，免费，MIT |
| [VS Code](https://code.visualstudio.com/docs/languages/markdown) | 代码编辑器加并排预览，KaTeX 公式，Mermaid | macOS、Windows、Linux，免费，[源码是 MIT](https://github.com/microsoft/vscode) |
| [妙言](https://github.com/tw93/MiaoYan) | 自选文件夹，源码编辑加同步预览，KaTeX、Mermaid、PlantUML、Markmap 和幻灯片 | Mac、iPhone、iPad，Mac 版 MIT 免费，App Store 版 ¥88 一次解锁三端 |

每一行都链到厂商自己的页面或仓库，2026 年 12 月 25 日核对过，别家的价格会变，这里就不写了。

想要最干净的所见即所得，并且会在 macOS、Windows 和 Linux 之间切换，选 Typora。想要一个互相链接的知识库，并且不介意自己维护插件，选 Obsidian。想要几乎没有界面的纯文字写作，公式能写就行、不用画图表，选 iA Writer。想要免费开源、Windows 和 Linux 也能用的，选 Zettlr 或 MarkText。日常就泡在 VS Code 里，笔记和代码放在一起，选 VS Code。

## 妙言适合什么

妙言是原生的 Mac 本地 Markdown 笔记应用，界面是文件夹、笔记列表和编辑器三栏，在设置（`⌘,`）里指定存储位置，笔记就是这个文件夹里的 `.md`、`.markdown` 或 `.txt` 文件。

[[figure:miaoyan-split-zh|妙言 Mac 版的分栏模式，左边是文件夹和笔记列表，中间源码里有一段 Mermaid，右边预览里是画出来的流程图。|分栏模式，中间是 Mermaid 源码，右边是画出来的流程图。]]

分栏模式把编辑区和预览区并排放，按 `⌘\` 切换，也可以在设置的编辑器页把默认模式设成分栏。README 解释过为什么不做所见即所得，原生 Swift 做这个很重也难保证稳定，分栏模式能让你一直对着 Markdown 原文写。

内置的有 KaTeX 数学与 `\ce` 化学公式、Mermaid、PlantUML 和 Markmap 图表、带实时补全与重命名自动改链的 `[[双链]]`、`#标签` 和 `todo:` 搜索筛选、`==高亮==`、行内脚注浮层、原生 S3 与 Cloudflare R2 图床上传、每篇笔记的版本历史、自动排版（`⌘⇧L`）、Word、HTML、PDF 和图片导出、`miao` 命令行工具，还有把带 `---` 分隔符的笔记变成幻灯片的演示模式（见 [Markdown 转幻灯片](/zh/blog/markdown-to-slides/)）。没有插件系统，没有的功能没办法自己加。

Mac 版以 MIT 协议开源免费（支持 GitHub 与 `brew install --cask miaoyan`），App Store 版支持先下载阅读并试写 5 篇笔记，¥88（美区 $12.99）一次买断永久解锁 Mac、iPhone 和 iPad 三端、无订阅，iPad 支持 `⌘\` 分栏，三端打开同一个 iCloud 云盘文件夹并支持接力（Handoff），可以从 [App Store 页面](https://apps.apple.com/app/id6759252269) 获取，直接看 [github.com/tw93/MiaoYan](https://github.com/tw93/MiaoYan) 上的代码，或者先在网页端 [Markdown 在线预览](/zh/tools/markdown-viewer/) 里试写一段。

## 妙言不适合什么

- 你想要所见即所得，妙言给不了，Typora 可以。
- 你想要插件生态、图谱定制或者看板，这是 Obsidian 的地盘。
- 你需要 Windows 或 Linux，妙言只有 Mac、iPhone 和 iPad，Mac 上要求 macOS 12 及以上。
- 你需要导出 EPUB 或 LaTeX，这两样 Typora 都有，不过[它的说明](https://support.typora.io/Export/)写着除了 HTML、PDF 和图片，其他格式都要先装 Pandoc。妙言自己能导出 Word、HTML、PDF 和图片，哪些情况还是走 Pandoc 更合适见 [Markdown 转 Word](/zh/blog/markdown-to-word/)。
- 你需要完全离线的 PlantUML，妙言会把 PlantUML 文本发到公共的 plantuml.com 服务器去渲染，这点在图表那篇里有展开。

## 选之前怎么验证

1. 建三篇笔记，一篇有表格和任务列表，一篇有 `$$` 公式和 Mermaid 代码块，一篇有图片。
2. 在访达里打开这个文件夹，确认每篇都是能直接读的 `.md`，图片是旁边的普通文件。
3. 用第二个编辑器打开同一个文件夹，如果两边显示都对，就说明没有被锁住。
4. 把手上最大的一篇笔记粘进去，在中间敲几个字。

四条都过了，不管选哪个编辑器，都可以放心当作笔记的默认入口。在不同工具之间真正能带走的是语法，所以手边放一份 [Markdown 语法速查](/zh/blog/markdown-cheat-sheet/) 是值得的。

## 常见问题

### 各个编辑器里的 Markdown 一样吗

核心部分一样，标题、强调、列表、链接和代码遵循 CommonMark。表格、任务列表和删除线来自 GitHub Flavored Markdown，脚注、公式和图表则取决于编辑器，依赖它们之前先实测一下。

### 妙言能和 Obsidian 或 Typora 一起用吗

可以，它们都能读一个放着 `.md` 文件的文件夹。同一时间只让一个编辑器在写，避免同步冲突，图片路径先在副本上试一遍。

### 原生应用就一定更好吗

不一定。原生应用不用带一个浏览器引擎，但更该问的是它能不能渲染你写的语法、文件是不是一直在你手里。妙言没有插件系统，自带什么就是什么。
