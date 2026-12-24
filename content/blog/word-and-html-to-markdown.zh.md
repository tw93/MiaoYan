把 Google 文档转成 Markdown，最快的办法是在电脑上打开文档，选文件 > 下载 > Markdown (.md)，什么都不用装，这一项默认就有。只要其中一段的话，先在工具 > 偏好设置里勾上启用 Markdown，选中文字点右键，用复制为 Markdown。手上是 Word 文件或者网页，就拖进或粘进妙言免费的 [网页和 Word 转 Markdown](/zh/tools/html-to-markdown/)，它在浏览器本地转换。

## Google 文档自带的 Markdown 导出

Google 在 [2024 年 7 月给文档加上了 Markdown 的导入和导出](https://workspaceupdates.googleblog.com/2024/07/import-and-export-markdown-in-google-docs.html)，个人账号和 Workspace 都能用，下面的菜单名来自它的[帮助页](https://support.google.com/docs/answer/12014036?hl=zh-Hans)，2026 年 12 月 25 日看过。

| 想要什么 | 在电脑上的 Google 文档里 |
| --- | --- |
| 整篇存成文件 | 文件 > 下载 > Markdown (.md) |
| 复制其中一段 | 选中以后点右键，复制为 Markdown |
| 把 `.md` 变成 Google 文档 | 文件 > 打开 > 上传，再选文件 |
| 把 Markdown 文字带格式贴进文档 | 点右键，从 Markdown 粘贴 |

右键菜单里找不到复制为 Markdown，是因为它默认关着，去工具 > 偏好设置里勾上启用 Markdown 就有了，下载和上传不受这个开关影响。

下载完先别急着删 Drive 里的原稿，Google 的帮助页没写图片、评论和修订建议会怎么处理，用纯文本编辑器打开 `.md` 看一眼每张图，如果有一行特别长、开头是 `data:image`，那是图片直接写进了文字里，文件会变大，手改也麻烦。想要一张张图片文件，就把同一篇文档下载成 Microsoft Word (.docx)，再用下面的 Pandoc 命令拆出来。

## 手上是什么就走哪条路

| 来源 | 最短的一条路 |
| --- | --- |
| 整篇 Google 文档 | 文件 > 下载 > Markdown (.md) |
| Google 文档里的一段 | 复制为 Markdown，普通复制再贴进[网页工具](/zh/tools/html-to-markdown/)也行 |
| 以文字和表格为主的 `.docx` | 拖进[网页工具](/zh/tools/html-to-markdown/) |
| 截图要单独存成文件的 `.docx` | 带 `--extract-media` 的 Pandoc |
| 网页 | 贴进网页工具，或者直接贴进妙言 |

## 为什么普通的复制粘贴会乱

从浏览器或文字处理软件里复制一段带排版的文字时，系统剪贴板里会同时放一份纯文本和一份 `text/html`。只取纯文本会把标题层级、超链接地址、加粗重点和表格边框一锅端清零，而直接拿原始 `text/html` 硬转成 Markdown，又会把各家编辑器奇奇怪怪的底层 DOM 脏活原封不动带进来：

- **Google 文档会在最外层套一个巨大的 `<b>` 标签**，从 Google Docs 复制几段话出来，根节点外头包着一层 `<b style="font-weight:normal;" id="docs-internal-guid-...">`，里面真正的加粗、斜体和删除线反而写在 `<span style="font-weight:700">` 或 `font-style:italic` 的行内样式里；只认标签名不看 CSS 样式的转换器，一粘出来整篇笔记全成了加粗黑体，原本的重点却丢了。
- **桌面版 Word 的列表根本不用 `<ul>` 和 `<ol>`**，从 Word 复制多级列表时，剪贴板里是一排连续的 `<p style="mso-list:l0 level1 lfo1">` 段落，项目符号被单独塞进 `<span style="mso-list:Ignore">·</span>` 里；如果不解析 `mso-list` 里的 `level` 层级并重建列表树，所有多级缩进都会塌成一排排带圆点的普通段落。
- **网页选区夹杂着大量界面噪音**，在 GitHub README 或技术文档页框选复制时，经常连着标题旁边的空白锚点图标 `<a href="...#install"></a>`、内联 `<svg>`、导航碎屑一起带出来，转完莫名其妙多出一行裸网址；反过来从 VS Code 或 Xcode 复制高亮代码时，剪贴板里的 HTML 全是没包 `<pre>` 的彩色 `<span>` 汤，硬当成网页去转反而会把代码换行全毁掉。

## 自带导出不够用的时候

### 1. 网页端在线转换：专治 Google 文档、Word 与杂乱网页

打开 [网页和 Word 转 Markdown](/zh/tools/html-to-markdown/)，在页面任意位置直接按 `⌘V` 粘贴，或者点左上角打开文件（也支持直接把文件拖进面板）读取 20 MB 以内的 `.docx` 与 `.html` 文件。整个解析过程都在当前浏览器标签页内完成，不会上传服务器，也不会往 `localStorage` 里留存任何文档内容。

拖入 `.docx` 时页面会按需加载 [Mammoth](https://github.com/mwilliamson/mammoth.js) 1.13.0，把文档解成结构化 HTML，随后无论是粘贴内容还是 Word 文档，都会先过两道清洗再生成右侧的 Markdown：

1. **拆解 Google 文档外壳与重建 Word 多级列表**，预处理脚本会剥掉 `docs-internal-guid` 以及声明了 `font-weight: normal` 的假粗体外壳，把 `span[style]` 里的字重、斜体和删除线样式还原成标准的 `<strong>`、`<em>` 与 `<del>`（标题内部的重复加粗会自动跳过），同时把连续的 `mso-list` 段落按 `level` 层级重新组装成嵌套有序或无序列表。
2. **白名单重建 DOM 与围栏自适应**，左侧预览区只保留白名单允许的结构标签、安全的链接协议、图片 `alt`、`colspan` 以及代码块的 `language-*` 语言标记，把脚本、样式表、SVG、表单和内嵌框架彻底拦在外面；转换时会自动把表格单元格里的竖线转义成 `\|`，把链接地址里的空格和中文做百分号编码，遇到代码内容本身含有三个反引号时还会自动加长外层围栏。

由于单个 `.md` 纯文本文件没法塞进二进制图片字节，Word 内嵌图片或 `data:` 截图不会直接写进文本，底部状态栏会明确报出跳过了几张内嵌图片；核对无误后点右上角复制 Markdown 或下载 .md，或者在 Mac 上点状态栏末尾的存进妙言就能直接落成新笔记。

### 2. 终端跑 Pandoc，适合带大量内嵌配图的 `.docx`

`.docx` 文件解开来其实是一个 ZIP 压缩包，里面所有插入的截图和图表都躺在 `word/media/` 目录下。需要把文字和所有内嵌图片一次性完整拆出来时，在终端切到你的笔记目录，用 [Pandoc](https://pandoc.org/MANUAL.html) 跑这一行：

```bash
pandoc -f docx -t gfm --extract-media=i --wrap=none input.docx -o note.md
```

这四个参数各自管一件事：

- `-f docx` 直接解析 Word 压缩包里的标题样式、表格、脚注与公式结构。
- `-t gfm` 指定输出 GitHub Flavored Markdown 风格的竖线表格、待办列表和 `~~删除线~~`，避开 Pandoc 默认那种不好读的多行网格表。
- `--extract-media=i` 会自动把文档里的所有内嵌图片解包存进当前目录的 `i/media/` 文件夹（比如 `i/media/image1.png`），并把 `note.md` 里的图片路径同步改好；妙言原生支持按笔记所在目录解析相对图片路径，本地 `i/` 目录约定和 HTML 缩放图片宽度的细节可以查看 [Markdown 图片：插入、调整大小与路径](/zh/blog/markdown-images/)。
- `--wrap=none` 禁止按 72 列硬折行，保证每一自然段落在源码里老老实实待在一行上。

反过来如果同事要你把写好的 Markdown 交回一份排版规整的 `.docx`，参考文档和字体的配法写在 [Markdown 转 Word：Pandoc 与妙言导出](/zh/blog/markdown-to-word/) 里；如果是整库搬迁 Notion 或印象笔记，则直接看 [把 Notion 和 Evernote 笔记导出为 Markdown](/zh/blog/migrate-notes-to-markdown/)。

### 3. 直接按 `⌘V` 粘贴进 Mac 版妙言

日常在浏览器里读技术文档、博客或大模型网页版回答，想摘几段放进 Mac 版妙言（[GitHub](https://github.com/tw93/MiaoYan) 开源版或 [App Store](https://apps.apple.com/app/id6759252269) 版），直接在笔记编辑区按 `⌘V` 就会触发内置的 `HtmlToMarkdown.swift` 转换器，里面专门针对写代码和记笔记做了三层防呆：

- **结构门槛判断**，只有剪贴板 HTML 里确实包含 `<h1>` 到 `<h6>`、`<table>`、`<ul>`、`<ol>`、`<blockquote>` 或 `<pre>` 这几类块级结构标签时才转成 Markdown；从代码编辑器里复制出来的纯 `<span>` 语法高亮代码不会误触发转换，直接走纯文本粘贴保留全部缩进。
- **代码块围栏内自动放行**，当你的光标正停在一段 ```` ``` ```` 代码围栏内部时，粘贴网页内容会自动退回纯文本，不会在代码块肚子里再套进一层代码围栏。
- **单行标题去井号与空锚点过滤**，从网页单独复制一行标题粘贴进笔记时只保留文字本身，不再多带一串井号，像 GitHub 标题末尾那种没有文字的锚点链接图标也会自动丢掉。

如果某一次你就是想丢掉一切网页格式只贴纯字，按 `⇧⌘V`（菜单栏编辑 > 粘贴并匹配样式）即可。有一处边界值得记一下：Mac 客户端内置粘贴目前基于系统 Foundation 的 HTML tidy 解析，还没有合入网页端工具那套拆解 Google 文档 `docs-internal-guid` 粗体壳和 Word `mso-list` 列表的预处理，从 Google 文档复制就用它自己的复制为 Markdown，从桌面版 Word 大段复制时先过一遍 [网页和 Word 转 Markdown](/zh/tools/html-to-markdown/) 再贴进笔记会干净得多。

## 转完之后顺手扫一眼这三处

1. **合并单元格的复杂表格**，标准 GFM 竖线表格不支持跨行 `rowspan` 合并，原 Word 文档里做过复杂纵向合并的表格转完会按行拆平，按 `⌘\` 打开分栏预览扫一眼对齐情况最稳妥。
2. **手调字号的假标题**，很多人在 Word 里写小标题习惯直接把普通段落框起来调大字号加粗，不套用标题 1、标题 2 这些样式，这类段落无论用 Mammoth 还是 Pandoc 转出来都只是加粗正文，需要手动补上 `## `。
3. **早年的 `.doc` 二进制老文档**，浏览器里的 Mammoth 和 `pandoc -f docx` 都只读基于 XML 的 `.docx` 格式，碰到早年 `.doc` 后缀的旧文件，先用 Word、Pages 文稿或 LibreOffice 重新另存为 `.docx` 再转。

## 常见问题

### Google 文档能直接导出 Markdown 吗？

能，在电脑上选文件 > 下载 > Markdown (.md) 就会存下整篇，个人账号和 Workspace 默认都开着，[Google 的帮助页](https://support.google.com/docs/answer/12014036)把它和复制为 Markdown、从 Markdown 粘贴、上传 `.md` 列在了一起。

### 右键里为什么没有复制为 Markdown？

它默认是关的，打开工具 > 偏好设置，勾上启用 Markdown，再选中文字点右键就有了。

### 网页和 Word 转 Markdown 在线工具会上传我的 `.docx` 合同或内部文档吗？

不会，Mammoth 解包和 HTML 转 Markdown 脚本全部在你的本地浏览器内存里运行，文件字节不发往任何外部服务器，页面关闭后也不会在浏览器 `localStorage` 里保留记录。

### 为什么我从 Google 文档直接粘贴到别的 Markdown 编辑器里整篇都变成了加粗？

因为 Google 文档往剪贴板写入 HTML 时，会在最外层包一个 `<b style="font-weight:normal" id="docs-internal-guid-...">` 标签，普通转换器只看 `<b>` 标签名就会把全文括进双星号，改用复制为 Markdown，或者先贴进 [网页和 Word 转 Markdown](/zh/tools/html-to-markdown/) 就能自动剥掉这层外壳。

### Word 文档里以前插的 `.emf` 或 `.wmf` 矢量剪贴画转完为什么显示不出来？

`pandoc --extract-media=i` 会忠实把 `.emf` 或 `.wmf` 文件解包到磁盘上，但现代浏览器和 WebKit 预览区不直接渲染这类 Windows 旧式图元文件，用 LibreOffice 或 ImageMagick 批量转成 `.png` 并替换引用后缀就能正常显示。

### 从 Excel 或 Numbers 框选单元格贴进来也能转成表格吗？

可以，电子表格复制到剪贴板时会自带标准 HTML `<table>` 结构，直接粘贴进 Mac 版妙言或在线转换页都会写成管道符表格；想在网页上交互增删行列并让中英文按两列宽等宽对齐，用旁边的 [Markdown 表格生成器](/zh/tools/markdown-table-generator/) 更顺手。
