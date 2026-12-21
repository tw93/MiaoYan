在 Mac 上挑开源的 Markdown 编辑器，想用 Swift 原生三栏笔记库配分栏实时预览、公式图表和双链就选妙言，习惯单窗格所见即所得就看 MarkText，写学术论文依赖 Zotero 引文和 Pandoc 导出就用 Zettlr，平时只在代码仓库旁边改单篇文档则用 CotEditor 或 VS Code 就够了。这几款工具读写的都是普通文件夹里的 `.md` 纯文本文件，花半个小时拿同一个目录试一圈，不用做任何格式转换就能试出哪款顺手。真正拉开日常体感的往往在开源协议徽章底下，原生 AppKit 应用共享系统排版引擎、内存占用轻，而基于 Electron 的跨平台编辑器用更大的体积换取了 Windows 和 Linux 的一致界面。

## 开源协议和底层架构在 Mac 上到底差在哪

挑开源软件时有两层底细比主题截图重要得多，第一层是开源协议和你实际装进电脑的二进制包是不是一回事。MIT 和 Apache-2.0 属于宽松协议，允许自由查看源码、修改、分发和商用，GPL-3.0 则要求修改后的衍生版本继续按 GPL-3.0 开源；核对时还要看安装包是不是直接由开源仓库编译出来的，比如微软在 GitHub 上的 `microsoft/vscode` 仓库源码是 MIT 协议，官网下载的正式发行版却附带专有许可条款，想要纯 MIT 编译产物得装社区构建的 VSCodium。妙言的 Mac 版全部源码以 MIT 协议放在 [GitHub](https://github.com/tw93/MiaoYan) 上，直接支持 Homebrew 安装，同时也在 [App Store](https://apps.apple.com/app/id6759252269) 提供一次买断的通用版本，顺带包进 iPhone 版、iPad 版和商店自动更新。

第二层差异在编辑与渲染底座。妙言和 CotEditor 是用 Swift 写的原生 AppKit 应用，编辑区直接跑在系统的 `NSTextView` 上，字体平滑、触控板惯性滚动、中文输入法候选框位置、系统服务菜单以及 `⌃A`、`⌃E`、`⌃K` 这些 Cocoa 原生光标键都由 macOS 统一接管，右侧预览也直接复用系统内置的 `WKWebView`；MarkText 和 Zettlr 则基于 Electron 构建，应用包里的 `Contents/Frameworks` 目录自带一整套 Chromium 浏览器内核和 Node.js 运行时，好处是一套代码通吃 macOS、Windows 和 Linux，代价是安装包更大，活动监视器里也会常驻好几个渲染辅助进程。

不确定手头的应用是原生编译还是网页套壳，或者想确认它跑的是不是 Apple Silicon 原生架构，在终端里敲两行命令就能看清：

```bash
file /Applications/MiaoYan.app/Contents/MacOS/MiaoYan
ls /Applications/MiaoYan.app/Contents/Frameworks
```

原生应用会返回 `Mach-O 64-bit executable arm64` 或同时包含 `x86_64` 与 `arm64` 的通用二进制信息，而 Electron 应用会在 `Frameworks` 目录里列出 `Electron Framework.framework`。

## 几款主流 Mac 开源编辑器各自擅长啥

| 编辑器 | 开源协议 | 技术底座 | 界面形态 | 适合场景 | 主要局限 |
| --- | --- | --- | --- | --- | --- |
| 妙言 | MIT（Mac 版） | Swift 6、AppKit | 三栏笔记库加分栏预览 | 日常笔记、技术文档、幻灯片演示 | 只做苹果生态，不做所见即所得与插件 |
| MarkText | MIT | Electron（Muya） | 单窗格所见即所得加源码模式 | 偏爱 Typora 式行内实时渲染 | 曾长期停更，长文与中文输入法需实测 |
| Zettlr | GPL-3.0 | Electron | 目录树、工作区、行内渲染 | Zotero 学术文献引用与 Pandoc 导出 | 不写论文的话工具栏偏繁杂 |
| MacDown | MIT | Objective-C、AppKit | 单文档双栏预览窗口 | 怀旧型单文件左右对照 | 原仓库 2020 年后停滞，新系统需找社区分支 |
| CotEditor | Apache-2.0（代码） | Swift、AppKit | 单文件纯文本窗口 | 查编码、看换行符、跑正则替换 | 没有 Markdown 渲染预览、公式和目录树 |
| VS Code / VSCodium | MIT（源码） | Electron | 代码工作区加预览标签页 | 跟代码放一起的 README 和工程文档 | 开发工具界面重，不像安静的笔记本 |

### 妙言

妙言（`tw93/MiaoYan`，MIT 协议，支持 macOS 12.0 及以上）按文件夹、笔记列表、编辑区三栏管理本地 `.md`、`.markdown` 和 `.txt` 文件，按 `⌘\` 就能切出 60fps 双向同步滚动的分栏预览。应用内置了离线可用的 KaTeX 数学公式、Mermaid 流程图、Markmap 思维导图以及 PlantUML 渲染，写上 `---` 分隔符按 `⌘4` 就能直接把笔记放成 Reveal.js 幻灯片，常用的 `==高亮==`、预览内联脚注浮窗和源码区直接点击勾选待办方框也都自带。写双链时敲 `[[` 会实时弹出可上下滚动的笔记标题补全列表，重命名笔记后整个笔记库里指向它的双链会自动跟着改名，并保留原有的别名和小标题锚点；文档信息面板会展示字数、字符、段落和阅读时间四项统计，下方的反向链接点一下就能跳过去，搜索框还能直接按 `#标签` 和 `todo:` 筛选待办。粘贴进笔记的图片默认存进当前目录的 `i/` 文件夹，也可以直接配置上传到 S3 或 Cloudflare R2 存储桶，访问密钥安全存在系统钥匙串里，终端用户还能装 `miao` 命令行做 `list`、`search`、`cat`、`open` 和 `new`。装之前想先看看它的排版底色和图表效果，可以把现成的 `.md` 拖进网页端免费的 [Markdown 在线预览](/zh/tools/markdown-viewer/) 里试读；想连闭源软件一起横向比对，可以翻看 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/) 和 [Mac 上更轻的 Obsidian 替代品](/zh/blog/obsidian-alternative-mac/)。

### MarkText

MarkText（`marktext/marktext`，MIT 协议）是开源阵营里最接近单窗格所见即所得的一款，底层靠自研的 Muya 引擎在输入时自动隐藏语法符号，同时也留了源码模式切换，内置 KaTeX 公式和 Mermaid 图表。把主力笔记搬过去之前值得先看一眼提交记录，前几年因为作者精力转向全职工作，仓库一度积压了不少中文输入法候选框错位和大表格光标跳动的议题，近期原作者 `@Jocs` 重新回到独立开发并在 `marktext.me` 恢复维护，正在逐步清理积压问题和推进新测试版。如果你长年写中文长稿，建议先拿几千字带表格的旧文实测一下输入法手感，所见即所得和源码分栏两种路线的取舍在 [Mac 上的 Typora 替代品](/zh/blog/typora-alternative-mac/) 里有详细拆解。

### Zettlr

Zettlr（`Zettlr/Zettlr`，GPL-3.0 协议）从第一天起就是冲着高校研究者和长篇论文作者做的，原生打通了 Zotero 与 JabRef 文献库，能直接读取 BibTeX、BibLaTeX 和 CSL JSON 引文数据，支持卡片盒笔记编号，底下调用 Pandoc 把 Markdown 一键编译成带参考文献格式的 Word、PDF 或 LaTeX 稿件。每天都要插引文角标的人用它会省掉大量脚本拼装功夫，平时只记工程笔记或会议纪要的话，这套围绕学术出版设计的面板就显得有些重了。

### MacDown

MacDown（`MacDownApp/macdown`，MIT 协议）早年几乎是 macOS 上双栏预览编辑器的代名词，用 Objective-C 和 AppKit 写成，打开单个 `.md` 文件左边敲字右边用 hoedown、MathJax 和 Prism 渲染页面。只是在如今的新款 Mac 上直接装原版要留心，原仓库最后一个正式版 `0.7.2` 停留在 2019 年底，2020 年之后基本不再合入维护，老的 Intel 编译包不仅需要 Rosetta 2 转译，在新系统上还会撞上公证拦截和 WebKit 排版兼容毛病；确实偏爱这种单窗口小工具的人，现在一般会改用社区接力维护并补齐签名的分支版本（比如 Homebrew 里的 `macdown-3000`）。

### CotEditor 与 VS Code

CotEditor（`coteditor/CotEditor`，源码采用 Apache-2.0 协议，图标等美术资源采用 CC BY-NC-ND 4.0）是 macOS 上极干净的 Swift 原生纯文本编辑器，查文件编码、转换 CRLF 换行符、跑复杂正则表达式飞快，但它定位就是单文档编辑器，刻意不做双栏渲染预览、数学公式和左侧笔记库目录树。VS Code 与 VSCodium 刚好站在另一头，当你的 `README.md` 和接口文档本来就跟 Swift 或 TypeScript 代码躺在同一个 Git 仓库里时，直接开内置预览看 KaTeX 和 Mermaid 最顺手，只是满屏的调试栏和插件通知并不适合拿来沉浸写长文。

## 装好之后怎么验证没有锁定风险

在终端里用 Homebrew 装好妙言开源版后，直接让它指向你现有的笔记文件夹就能开始用：

```bash
brew install --cask miaoyan
```

打开妙言按 `⌘,` 呼出「设置」，在「通用」页找到「笔记位置」点「更改」，选一个自己的普通目录（比如 `~/Documents/Notes` 或者 iCloud 云盘下的文件夹），再点同一行跳出来的「重新启动」按钮就完成了。

不管是选妙言还是别的开源工具，正式把攒了几年的笔记交出去之前，都可以拿一份文件夹副本做三项核对：

1. **检查换行规则**，妙言「设置」里的「编辑器」分页默认把「换行方式」设为「每次换行」，也就是敲一次回车预览里就另起一行；如果你手头的旧文档严格遵循 CommonMark 空一行才分段，把它切成「GitHub 风格」两边就对齐了。
2. **核对图片引用路径**，写成 `./assets/chart.png` 的标准相对路径在 Zettlr、VS Code、MarkText 和妙言里都能正常解析；往妙言里直接粘贴截图默认会存进笔记同级的 `i/` 目录并写成 `/i/name.png`，如果后续还要经常丢给 Pandoc 处理，可以在设置里配好 S3 或 Cloudflare R2 图床直接生成公网链接。
3. **双编辑器互开验证**，挑一篇同时带 GFM 表格、`$E = mc^2$` 公式和 `mermaid` 流程图的文件，分别用妙言和 CotEditor 打开，在访达里确认磁盘上的文件始终是干干净净的 UTF-8 纯文本，没有任何私有打包壳。

## 常见问题

### Mac 上用 Homebrew 装的妙言开源版和 App Store 版有啥区别？

Mac 端的编辑器代码和功能是一样的，从 [GitHub](https://github.com/tw93/MiaoYan) 或 `brew install --cask miaoyan` 装的是完全免费的 MIT 开源版；[App Store](https://apps.apple.com/app/id6759252269) 版支持下载试写 5 篇，¥88（美区 $12.99）一次买断永久解锁 Mac、iPhone 与 iPad 三端、无订阅，并附带三端系统接力（Handoff）和商店自动更新。

### 为什么开源列表里没有 Obsidian？

不少人因为经常在 GitHub 上装开源的 Obsidian 社区插件，误以为它本身也是开源软件，其实 Obsidian 客户端本体是闭源商业软件，个人免费使用但源码并不公开，也不采用 OSI 认证的开源协议。

### 可以用妙言和 VS Code 或 Zettlr 同时打开同一个笔记文件夹吗？

可以，这几款软件读写的都是磁盘上的普通 `.md` 文件，妙言也会自动跳过 `.vscode` 和 `.git` 这类隐藏目录；平时只要别在两个窗口里同时改同一篇就行，万一妙言打开某篇笔记时磁盘文件被外部改写了，未保存的内容会自动备份进 `.miaoyan-conflicts` 目录。

### 万一在用的开源编辑器以后停更了怎么办？

因为每篇笔记从头到尾都是访达里看得见的纯文本文件，不困在任何私有数据库里，就算像原版 MacDown 那样停更，也不需要找导出按钮，直接换另一个编辑器指向同一个文件夹就能接着写，懂开发的话还能按开源协议自己拉源码编译。
