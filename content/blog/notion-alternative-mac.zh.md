如果你用 Notion 主要是记个人笔记、写文章草稿和整理私人知识库，却越来越在意打开慢、离线不稳、数据锁在云端以及导出后满屏乱码文件名，妙言是一个更轻的原生苹果生态本地 Markdown 替代品。每篇笔记就是你文件夹里的普通 `.md` 文件，支持左右分栏实时预览、`[[双链]]`、反向链接、`#标签` 与 `todo:` 筛选、版本历史、访达空格快速预览，以及 Word、PDF、HTML 和 PPT 导出。妙言不做多人协作权限和关系型数据库，它替代的是 Notion 里个人写作与知识记录这一半。

## 为什么很多个人用户会离开 Notion

Notion 在团队 Wiki、项目协作和关系型数据库上很强，但只用来在 Mac 上记个人笔记时，五个问题很常见：

- **启动速度与离线体验。** Notion 围绕云端工作区设计，[定价页](https://www.notion.com/zh-cn/pricing)把自动离线下载放在付费套餐里，没提前下载过的页面断网就打不开，本地的 `.md` 文件则一直在硬盘上。
- **数据所有权与本地 AI 工具。** 内容锁在 Notion 服务器上的专有块结构里，没法直接用 Git、时间机器、`ripgrep`，也没法让 Claude Code、Codex 等本地 AI 工具直接扫描和读写你的笔记库。
- **导出清理麻烦。** Notion 导出的 Markdown & CSV 会给每个文件和文件夹加上 32 位十六进制 UUID，提示块变成原始 `<aside>` HTML，图片藏在带 UUID 的子目录里，直接丢进本地编辑器非常凌乱。
- **块级编辑写长文偏重。** 几十上百个独立 Block 在跨段选字、整理代码和导出成干净文档时，不如纯文本 Markdown 利落。
- **持续订阅成本。** 更长版本历史、更大附件和自动离线缓存都绑在按月收费的方案里，按 2026 年底公开价年付约 $10 到 $20 每人每月。

## 搬到妙言能换来什么

- **Mac、iPhone 和 iPad 全端本地纯文件。** 笔记就是你选定目录里的 `.md`、`.markdown` 或 `.txt`。把文件夹放在 iCloud 云盘里，iPhone 和 iPad 版打开同一份文件，也支持三端接力 Handoff。见 [本地优先的 Markdown 笔记](/zh/blog/local-first-markdown-notes/)。
- **原生 Swift，打开就能写。** 没有 Electron 运行时，不依赖网络。在访达里选中任何 `.md` 文件按空格键，就能通过妙言的原生 Quick Look 扩展直接排版预览。
- **双链、反向链接与快速筛选。** 输入 `[[` 实时补全标题，在妙言内改名自动更新全库入链，按 `⌘⌥I` 打开文档信息能直接点击反向链接，搜索框支持 `#标签` 和 `todo:` 筛选。见 [Markdown 笔记里的 Wikilink 与反向链接](/zh/blog/wikilinks-and-backlinks/)。
- **内置公式、图表与多格式导出。** 按 `⌘\` 左右分栏同步预览，支持 KaTeX 数学与 `\ce` 化学公式、Mermaid / PlantUML / Markmap 导图、GitHub `> [!NOTE]` 提示块、按 `⌥⌘P` 进入 PPT 模式，以及直接导出 `.docx` 格式 Word、PDF、HTML 和长图。
- **一次买断无订阅。** Mac 版在 GitHub 上 MIT 开源免费，App Store 版可先下载阅读并试写 5 篇，¥88、美区 $12.99 一次买断永久解锁 Mac、iPhone 和 iPad。

## 哪些场景依然更适合留在 Notion

如果你的日常离不开下面几项，继续用 Notion 更合适，或者把团队协作留在 Notion、个人笔记迁到妙言：

- **关系型数据库与多视图管理。** 看板、日历、关联汇总、公式列和筛选视图，纯 Markdown 文件夹原生做不到。
- **多人实时协作与细粒度权限。** 团队空间、评论审阅、访客权限和公开网页分享是 Notion 擅长的部分。
- **Windows、Linux 或 Android 跨平台。** 妙言只做 macOS、iOS 和 iPadOS 原生应用。

如果想进一步比较本地知识库与云端工作区的取舍，可以看 [Obsidian 和 Notion 怎么选](/zh/blog/obsidian-vs-notion/)。

## 如何把 Notion 内容干净地导出并迁入妙言

直接解压 Notion 的 Markdown 导出包，往往会遇到 32 位 UUID 后缀、百分号编码断链和 `<aside>` 原始标签。按下面三步可以在浏览器本地一次性整理干净：

1. **在 Notion 里导出 Markdown & CSV。** 打开顶层页面，或者在 **Settings > General > Export all workspace content** 导出整个工作区，选择 **Markdown & CSV**，勾选 **Include subpages**，下载 `.zip` 压缩包。
2. **直接导入，或者先清理。** 在 Mac 上点妙言文件菜单里的导入，选这个 `.zip`，笔记连同图片会放进单独的一个文件夹，第 3 步就不用做了。不想装应用、只要干净的文件，就把 `.zip` 拖进 [Roam / Notion 转标准 Markdown 工具](/zh/tools/notes-to-markdown/)，它会自动解开 Notion 常见的嵌套 `ExportPart-1.zip`，全程本地运行不上传：
   - 自动去掉每一级文件夹和 `.md` 文件名末尾的 32 位十六进制 UUID。
   - 把带百分号编码和 UUID 的内部链接自动改写为干净的 `[[双链]]`，也可以切回标准相对 `.md` 链接。
   - 把 Notion 的 `<aside>` 提示块转换成妙言和 GitHub 通用的 `> [!NOTE]`、`> [!TIP]` 或 `> [!WARNING]`。
   - 把页面对应 UUID 子目录里的图片自动汇总到同级 `i/` 目录并改写图片路径，搬进妙言后直接正常显示。
   - 数据库导出的 `.csv` 文件会去掉 UUID 后原样保留，不丢数据。
3. **在妙言里打开清理后的文件夹。** 把下载的新 `.zip` 解压到你的笔记目录，比如 iCloud 云盘里，在妙言里按 `⌘,` 打开设置，点笔记位置旁的更改选中该文件夹，重启即可。

需要手动命令行批处理或对比 Evernote 迁移的，可以参考 [把其他笔记迁移成 Markdown](/zh/blog/migrate-notes-to-markdown/)。

## 并排对照

| | Notion | 妙言 |
| --- | --- | --- |
| 数据存储 | 云端块数据库 | 本地纯文本 `.md` 文件夹 |
| 离线与速度 | 部分页面离线缓存，Web/Electron 架构 | 本地离线文件，Swift 6 原生 |
| 数据库与协作 | 关系型数据库、多视图、团队权限 | 无，专注个人写作与知识库 |
| 链接与 AI 兼容 | 云端链接，需走 API 接入工具 | `[[双链]]`、反向链接，Git、`rg` 和 AI Agent 直接读目录 |
| 导出格式 | PDF、HTML、带 UUID 的 Markdown & CSV | 原生导出 Word `.docx`、PDF、HTML、长图与 PPT |
| 价格 | 免费版，Plus $10/月、Business $20/月年付 | Mac 版在 GitHub 和 Homebrew 开源免费，App Store ¥88 或美区 $12.99 一次买断三端通用 |

Notion 的定价与导出规则基于 2026 年 12 月查阅的公开文档。

Mac 版在 [GitHub](https://github.com/tw93/MiaoYan) 以 MIT 开源免费提供，也支持 `brew install --cask miaoyan`；[App Store](https://apps.apple.com/app/id6759252269) 通用版支持先下载试写 5 篇，¥88、美区 $12.99 一次买断解锁 Mac、iPhone 和 iPad，无订阅。想看更多 Mac 端编辑器横向对比，见 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/)。

## 常见问题

### Notion 导出的文件名里那一长串 32 位字符怎么批量去掉？

把 Notion 导出的 `.zip` 直接拖进浏览器本地运行的 [Roam / Notion 转标准 Markdown 工具](/zh/tools/notes-to-markdown/) 即可。它会自动去掉所有文件夹和文件末尾的 32 位 ID，同步修正笔记之间的内部链接，并把图片整理到 `i/` 目录，全程不上传服务器。

### 从 Notion 迁移到妙言后，里面的图片还能正常显示吗？

可以。在 Notion 导出时选 Markdown & CSV 并勾选包含子页面，再用清理工具处理 `.zip`，工具会把图片移到同级 `i/` 目录并改写为 `i/图片名`，解压后妙言预览可直接加载。

### Notion 里的数据库导出后会变成什么？

[Notion 会把数据库里的每一行页面导出](https://www.notion.com/zh-cn/help/export-your-content)为单独的 `.md` 文件，同时把整张表的属性导出为一个 `.csv` 文件。妙言不提供交互式数据库视图，简单的清单可以改用 Markdown 表格或 YAML front matter，复杂项目管理继续留在 Notion 更合适。

### 可以工作用 Notion、个人笔记用妙言吗？

完全可以，这也是最常见的组合：团队共享文档和数据库留在 Notion，个人日常记录、技术文章和草稿放在妙言的本地文件夹里，两边互不打扰。
