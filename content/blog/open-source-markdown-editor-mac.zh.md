Mac 上值得试的开源 Markdown 编辑器主要有七款，选哪款看你平时写什么：有一整个文件夹的笔记、需要分栏预览、公式图表和访达快速预览用妙言，喜欢像文本编辑那样单文件秒开用 MarkEdit，写带引文的论文用 Zettlr，喜欢边写边出格式用 MarkText，文档和代码放一起用 VS Code，临时改个纯文本用 CotEditor，想要最简单的左右两栏用 MacDown 3000。它们读写的都是普通的 `.md` 文件，拿同一个文件夹的副本让两款各开一遍，半小时就能比出来。妙言是我做的，所以它适合什么、不适合什么，下面都会写。

## 开源协议和底层架构在 Mac 上到底差在哪

挑开源软件时有两层底细比主题截图重要得多，第一层是开源协议和你实际装进电脑的二进制包是不是一回事。MIT 和 Apache-2.0 属于宽松协议，允许自由查看源码、修改、分发和商用，GPL-3.0 则要求修改后的衍生版本继续按 GPL-3.0 开源；核对时还要看安装包是不是直接由开源仓库编译出来的，比如 [`microsoft/vscode`](https://github.com/microsoft/vscode) 仓库是 MIT 协议，官网下载的正式版用的却是[微软自己的许可条款](https://code.visualstudio.com/license)，想要 MIT 协议的安装包就装 [VSCodium](https://vscodium.com/)，它从同一份源码编译，遥测也关掉了。妙言的 Mac 版全部源码以 MIT 协议放在 [GitHub](https://github.com/tw93/MiaoYan) 上，直接支持 Homebrew 安装，同时也在 [App Store](https://apps.apple.com/app/id6759252269) 可以免费下载，多了 iPhone 和 iPad 版，一次解锁三端都能用。

第二层差异在编辑与渲染底座。妙言和 CotEditor 是用 Swift 写的原生 AppKit 应用，编辑区直接跑在系统的 `NSTextView` 上，字体平滑、触控板惯性滚动、中文输入法候选框位置、系统服务菜单以及 `⌃A`、`⌃E`、`⌃K` 这些 Cocoa 原生光标键都由 macOS 统一接管，右侧预览也直接复用系统内置的 `WKWebView`；MarkText 和 Zettlr 则基于 Electron 构建，应用包里的 `Contents/Frameworks` 目录自带一整套 Chromium 浏览器内核和 Node.js 运行时，好处是一套代码通吃 macOS、Windows 和 Linux，代价是应用更大，活动监视器里也会多出好几个辅助进程，具体差多少可以看[体积和内存的实测](/zh/blog/mac-markdown-editor-benchmark/)，下面有四款在里面。

不确定手头的应用是原生编译还是网页套壳，或者想确认它跑的是不是 Apple Silicon 原生架构，在终端里敲两行命令就能看清：

```bash
file /Applications/MiaoYan.app/Contents/MacOS/MiaoYan
ls /Applications/MiaoYan.app/Contents/Frameworks
```

原生应用会返回 `Mach-O 64-bit executable arm64` 或同时包含 `x86_64` 与 `arm64` 的通用二进制信息，而 Electron 应用会在 `Frameworks` 目录里列出 `Electron Framework.framework`。

## 几款主流 Mac 开源编辑器各自擅长啥

| 编辑器 | 价格与协议 | 底层架构 | 适合场景 | 主要局限 |
| --- | --- | --- | --- | --- |
| [妙言](https://github.com/tw93/MiaoYan) | Mac 版 MIT 免费；可选 App Store ¥88（$12.99）一次买断三端 | 原生 Swift 6（AppKit） | 一整个笔记文件夹、分栏预览、离线公式图表、访达快速预览、PPT 与命令行 | 只有苹果平台，没有所见即所得和插件 |
| [MarkEdit](https://github.com/MarkEdit-app/MarkEdit) | 免费，MIT | 原生 macOS 外壳 + CodeMirror 6 | 类似「文本编辑」的单文件快速编辑，约 4 MB，超大文件流畅 | 无文件夹笔记库，预览需装扩展，新版需 macOS 26+ |
| [Zettlr](https://github.com/Zettlr/Zettlr) | 免费，GPL-3.0 | Electron | 用 Zotero 和 Pandoc 写论文 | 普通笔记用不上那么多面板 |
| [MarkText](https://github.com/marktext/marktext) | 免费，MIT | Electron | 边写边看到格式 | 2026 年以前四年没有发版 |
| [VS Code](https://github.com/microsoft/vscode)、[VSCodium](https://vscodium.com/) | 免费（源码 MIT；VSCodium 二进制 MIT） | Electron | 和代码放在一起的文档 | 笔记外面包着整个开发工具 |
| [CotEditor](https://github.com/coteditor/CotEditor) | 免费，代码 Apache-2.0 | 原生 Swift | 临时修改、查编码、跑正则 | 没有预览，要 macOS 26 |
| [MacDown 3000](https://github.com/schuyler/macdown3000) | 免费，MIT | 原生 Objective-C | 单个文件，源码和预览并排 | 没有笔记列表 |

每一行都链到项目自己的页面，协议、版本和系统要求截至 2027 年 1 月 1 日已逐一核对。

### MarkEdit

[MarkEdit](https://github.com/MarkEdit-app/MarkEdit) 定位成专门写 Markdown 的 macOS「文本编辑」，把原生窗口体验、快捷指令和 AppleScript 支持与 [CodeMirror 6](https://codemirror.net/) 结合在一起，安装包约 4 MB，多光标编辑和大文件打开都非常快（2026 年 12 月发布 v1.38.0，MIT 协议）。它不是笔记库应用，没有三栏目录树，也不内置分栏预览（预览和隐藏语法需要通过扩展实现），也没有 iPhone 或 iPad 版；最新版要求 macOS 26+，旧系统需在 Releases 里下载 macOS 12 至 15 的对应构建。

### Zettlr

[Zettlr](https://www.zettlr.com/) 是给学术写作做的，能接 Zotero、JabRef 和 Juris-M 的文献库，自带 Pandoc，可以导出 Word、PDF 和 LaTeX，[编辑区](https://docs.zettlr.com/en/editor/)里直接就能看到渲染好的公式和 Mermaid 图。写东西离不开 `.bib` 文件的话先试它，不用文献管理的话，界面里有不少东西是用不上的。

### MarkText

[MarkText](https://github.com/marktext/marktext) 是开源里最像 Typora 的一款，一个窗格里边写边隐藏语法符号，需要的时候能切到源码模式，支持 KaTeX 公式，还有 [Mermaid 和 Vega 图表](https://marktext.me/)。它的发版记录中间断过很久，0.17.1 是 2022 年 3 月，下一个 0.19.0 已经到了 2026 年 5 月，之后一直在更新，0.24.0 是 2026 年 12 月 1 日发的，网上不少写它停更的文章就是那几年留下来的，看之前先看日期。长期写中文的话，先拿一篇带大表格的旧文试试输入法，所见即所得和分栏预览怎么选见 [Mac 上的 Typora 替代品](/zh/blog/typora-alternative-mac/)。

### VS Code 与 VSCodium

`README.md` 和接口文档本来就在 Git 仓库里的话，手边开着的编辑器就够用，[内置预览](https://code.visualstudio.com/docs/languages/markdown)按 `⌘K V` 开在源码旁边，KaTeX 公式和 Mermaid 图不装插件也能渲染，另外还有一个实验性的编辑器，可以直接在渲染后的页面里改字。它没有笔记列表，界面也是照着写代码来的。

### CotEditor

[CotEditor](https://coteditor.com/) 是 Swift 写的原生纯文本编辑器，查编码、换换行符、跑正则替换很顺手，Markdown 只做语法着色，不渲染，所以没有预览、公式和图表。现在的版本要 macOS 26 才能装，另外代码是 Apache 协议，图标和图片用的是 CC BY-NC-ND 4.0。

### MacDown 与 MacDown 3000

[MacDown](https://github.com/MacDownApp/macdown) 当年让很多 Mac 用户习惯了左边源码右边预览的单文件窗口，最后一个正式版 0.7.3 停在 2020 年 1 月。[MacDown 3000](https://macdown.app/) 把它接了下来，Intel 和 Apple 芯片都是原生，macOS 11 就能用，协议还是 MIT，2026 年 12 月 21 日刚发了 3000.0.9。

### 妙言

[妙言](https://github.com/tw93/MiaoYan) 管的是一个放着 `.md`、`.markdown` 和 `.txt` 的文件夹，三栏分别是文件夹、笔记列表和原生 Swift 6 编辑区，按 `⌘\` 打开 60fps 同步滚动的分栏预览，按 `⌘5` 可固定侧边目录。KaTeX、Mermaid 和 Markmap 都打包在应用里，离线能用，同时自带原生 macOS [访达快速预览扩展](/zh/blog/finder-quick-look-markdown-mac/)（在访达按空格即可排版预览 `.md`）；`[[双链]]` 输入时有补全且改名自动联动，搜索认 `#标签` 和 `todo:`，带 `---` 分隔符的笔记按 `⌥⌘P` 就能当幻灯片放，导出支持 Word（`.docx`）、HTML、PDF 和 PNG，终端与 AI Agent 用户还可以用 `miao` 命令行（`list`、`search`、`tags`、`todos`、`backlinks`、`cat`、`open`、`new`），macOS 12 就能装。

[[figure:miaoyan-split-zh|妙言 Mac 版，左边是文件夹，旁边是笔记列表，中间是 Markdown 源码，右边是渲染后的笔记和 Mermaid 流程图。|妙言里的一个笔记文件夹，中间写源码，右边看渲染后的页面。]]

下面这几种情况别的更合适，想在原地看到格式用 MarkText，要插引文用 Zettlr，要插件或者要在 Windows、Linux 上用选 VS Code，另外妙言的 PlantUML 要联网，图的文字会发到公共的 plantuml.com 去画。装之前想看看它渲染出来的样子，可以把文件拖进网页端的 [Markdown 在线预览](/zh/tools/markdown-viewer/)，闭源软件放在一起比的见 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/) 和 [Mac 上更轻的 Obsidian 替代品](/zh/blog/obsidian-alternative-mac/)。

## 装好之后怎么验证没有锁定风险

这几款 Homebrew 里都有，挑想试的装就行：

```bash
brew install --cask miaoyan
brew install --cask markedit
brew install --cask zettlr
brew install --cask mark-text
brew install --cask vscodium
brew install --cask coteditor
brew install --cask macdown-3000
```

妙言装好以后按 `⌘,` 打开设置，在通用页的笔记位置点更改，选好文件夹再点同一行出现的重新启动。不管选哪款，把攒了几年的笔记交给它之前，先拿一份文件夹副本核对三件事：

1. **检查换行规则**，妙言设置里的编辑器页默认把换行方式设为每次换行，也就是敲一次回车预览里就另起一行；如果你手头的旧文档严格遵循 CommonMark 空一行才分段，把它切成 GitHub 风格两边就对齐了。
2. **核对图片引用路径**，写成 `./assets/chart.png` 的标准相对路径在 Zettlr、VS Code、MarkText 和妙言里都能正常解析；往妙言里直接粘贴截图默认会存进笔记同级的 `i/` 目录并写成 `/i/name.png`，如果后续还要经常丢给 Pandoc 处理，可以在设置里配好 S3 或 Cloudflare R2 图床直接生成公网链接。
3. **双编辑器互开验证**，挑一篇同时带 GFM 表格、`$E = mc^2$` 公式和 `mermaid` 流程图的文件，在要试的编辑器里改一个字保存，再用 CotEditor 这样的纯文本编辑器打开，看看除了那个字以外有没有别的地方被改动。

## 常见问题

### Mac 上用 Homebrew 装的妙言开源版和 App Store 版有啥区别？

Mac 端的编辑器代码和功能是一样的，从 [GitHub](https://github.com/tw93/MiaoYan) 或 `brew install --cask miaoyan` 装的是完全免费的 MIT 开源版；[App Store](https://apps.apple.com/app/id6759252269) 版支持下载试写 5 篇，¥88（美区 $12.99）一次买断永久解锁 Mac、iPhone 与 iPad 三端、无订阅，并附带三端系统接力（Handoff）和商店自动更新。

### 为什么开源列表里没有 Obsidian？

不少 Obsidian 社区插件在 GitHub 上是开源的，但 Obsidian 应用本身是闭源的，它[个人和商用都免费](https://obsidian.md/license)，和开源是两回事。

### 可以用妙言和 VS Code 或 Zettlr 同时打开同一个笔记文件夹吗？

可以，这几款软件读写的都是磁盘上的普通 `.md` 文件，妙言也会自动跳过 `.vscode` 和 `.git` 这类隐藏目录；平时只要别在两个窗口里同时改同一篇就行，万一妙言打开某篇笔记时磁盘文件被外部改写了，未保存的内容会自动备份进 `.miaoyan-conflicts` 目录。

### 万一在用的开源编辑器以后停更了怎么办？

因为每篇笔记从头到尾都是访达里看得见的纯文本文件，不困在任何私有数据库里，就算像原版 MacDown 那样停更，也不需要找导出按钮，直接换另一个编辑器指向同一个文件夹就能接着写，懂开发的话还能按开源协议自己拉源码编译。
