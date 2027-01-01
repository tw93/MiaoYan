在 Chrome 或 Edge 里直接打开本地 `.md` 文件或者 GitHub 的 raw Markdown 链接，默认只会看到一堆带井号和竖线的纯文本。装一个离线、最小权限的 Markdown 预览扩展，就能在标签页里直接得到舒服的排版体验，也不用把文档上传到任何服务器。

## 挑浏览器 Markdown 扩展先看权限

不少同类扩展会申请 `<all_urls>` 权限，等于允许读取你访问的每一个网站。安装前最好先看一眼它的 `manifest.json` 范围。

开源的妙言 Markdown 预览扩展（MIT 协议，[Chrome 应用商店](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee)、[Microsoft Edge 加载项](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki)、[GitHub 源码](https://github.com/tw93/miaoyan-chrome)）把 `host_permissions` 和 `content_scripts` 严格限制在 Markdown 文件路径上：

- 本地路径：`file://*/*.md`、`.markdown`、`.mdown`、`.mkd`
- 在线路径：以这些后缀结尾的 `http://` 和 `https://` 地址（支持 GitHub raw 等带参数的链接）

它**不申请 `<all_urls>`**，也不会去改动 GitHub 仓库的普通网页界面。

## 离线内置了哪些能力

全部渲染库都随扩展本地打包，不请求外部 CDN，也不做任何统计上报：

| 能力 | 实际表现 |
| --- | --- |
| 主题配色 | 浅色暖纸（`#FDFCF9`）与深色炭灰（`#1E1D1B`），跟随系统或手动切换 |
| 图表与公式 | 内置 Mermaid `11.14`、KaTeX `0.16`（含 `mhchem` 化学式）与 Markmap `0.14`，仅在文档含对应语法时按需注入 |
| GFM 与扩展 | 表格、任务列表、`==高亮==`、YAML Frontmatter 折叠、GitHub 提示框（`NOTE`、`TIP`、`IMPORTANT`、`WARNING`、`CAUTION`）、代码一键复制 |
| 中英文混排 | 可选开启妙言同款中英文自动加空格（不碰代码和公式），中文保持正体强调 |
| 打印与导出 PDF | 打印时自动隐藏顶部工具栏和侧边目录 |

因为图表和公式库是按需加载的，打开普通纯文本 `.md` 非常快。

## 开启本地 `file://` 文件预览

Chrome、Edge、Arc 和 Brave 出于安全默认，不允许扩展读取本地文件。从 [Chrome 应用商店](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee) 或 [Microsoft Edge 加载项](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki) 安装完成后多做一步即可：

1. 打开 `chrome://extensions`（Edge 里打开 `edge://extensions`）。
2. 找到「妙言 Markdown 预览」，点「详情」。
3. 打开「允许访问文件网址」。
4. 把任意本地 `.md` 文件拖进浏览器标签页就能阅读。

开启之后，扩展还会监听本地文件变化，你在编辑器里按保存，浏览器预览会自动刷新。

## 阅读页单键快捷键

| 按键 | 功能 |
| --- | --- |
| `T` | 展开或收起左侧标题大纲 |
| `R` | 在渲染视图和原始 Markdown 源码之间切换 |
| `D` | 切换浅色与深色模式 |

在 macOS 上还可以点工具栏里的「在妙言中打开」，通过 `miaoyan://new` 直接把文档交给桌面端。

## 扩展、网页工具和客户端怎么选

| 方式 | 适合场景 | 是否离线 |
| --- | --- | --- |
| Chrome / Edge 扩展 | 直接在浏览器标签页里读本地 `.md` 和 GitHub raw 链接 | 是 |
| [Markdown 在线预览](/zh/tools/markdown-viewer/) | 临时粘贴编辑、复制到公众号、转 Word/HTML/PDF | 浏览器本地运行 |
| 妙言桌面客户端 | 管理整个笔记文件夹、分栏写作、双链、版本历史与访达快速预览 | 是 |

写开源文档前如果想核对章节结构，可以看 [README 怎么写](/zh/blog/how-to-write-a-readme/)，桌面端打开方式见 [Mac 上怎么打开 .md 文件](/zh/blog/open-md-file-mac/)。

## 常见问题

### 装完扩展打开本地 `.md` 还是纯文本怎么办？

Chromium 系浏览器默认禁用扩展访问本地文件。打开 `chrome://extensions`（或 `edge://extensions`），进扩展详情开启「允许访问文件网址」即可。

### 会影响 GitHub 正常的仓库网页吗？

不会。扩展只在纯文本 `.md`、`.markdown`、`.mdown`、`.mkd` 文档上生效，不会注入普通 HTML 网页。

### 会把我的本地文档上传到服务器吗？

不会。解析、高亮、Mermaid、KaTeX 和 Markmap 都在本地浏览器里完成，零遥测、零外部 CDN 请求。

### 支持哪些浏览器？

支持 Chrome、Edge、Arc、Brave 等支持 Manifest V3 的 Chromium 内核浏览器。
