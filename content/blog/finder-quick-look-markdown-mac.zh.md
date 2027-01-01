在访达里选中 `.md` 文件按空格键，就会打开快速预览（Quick Look）。macOS 默认只会把它当成纯文本显示，井号、表格竖线和反引号全都原样露在外面，除非有应用为 Markdown 注册了快速预览扩展。装了妙言（V4.14.0 及以上）之后，在访达里按空格就能离线看到排版好的标题、表格、待办清单、GitHub 提示框和代码高亮。

## 访达快速预览是怎么渲染 Markdown 的

现代 macOS 使用沙盒化的 `QLPreviewProvider` 扩展，取代了早年的 `.qlgenerator` 插件。当你选中一份 `.md` 按空格时：

1. 访达先读取文件的统一类型标识符（UTI），找到支持它的快速预览扩展。
2. 扩展在独立的沙盒进程里启动，系统只把你选中的那**一个**文件交给它读。
3. 对于数据型扩展（`QLIsDataBasedPreview`），扩展在内存里生成 HTML 或 PDF 数据，再交回访达显示。

妙言的扩展（`MiaoYanQuickLook`）在 `PreviewProvider.swift` 里限制单次最多读取 5 MB，避免误点超大日志时卡住访达；再用 `NoteText.decode` 自动识别文本编码，返回一份 `820 × 960` 的自包含 HTML 页面。

## 妙言快速预览离线支持哪些语法

| 语法元素 | 访达快速预览表现 | 说明 |
| --- | --- | --- |
| 标题、加粗、斜体、链接 | 支持 | 由 `CMarkGFM` 原生解析 |
| 表格、删除线、自动链接、任务列表 | 支持 | 开启了 `table`、`strikethrough`、`autolink`、`tasklist`、`tagfilter` 扩展 |
| `==高亮==` 与 GitHub 提示框（`[!NOTE]`） | 支持 | 样式与妙言正文预览一致 |
| `[[笔记名\|别名]]` 双链 | 显示别名文本 | 在表格解析前处理，避免竖线误切单元格 |
| 代码块 | 支持语法高亮 | 使用零 JS 高亮器（`QuickLookSyntaxHighlighter`） |
| 浅色与深色模式 | 跟随系统 | 浅色暖纸 `#FDFCF9`，深色炭灰 `#1E1D1B` |
| 本地相对图片（如 `i/photo.png`） | 浅灰文件名胶囊 | 访达沙盒不授予同级文件夹读取权限 |

整个扩展完全离线、零 JavaScript，所以打开速度很快，也能放心预览从网上下载的 `.md` 文件。

## 为什么相对路径的本地图片显示不出来

很多人第一次按空格预览带 `![示意图](i/diagram.png)` 的笔记都会奇怪图片去哪了。这不是渲染出错，而是 macOS 的沙盒机制决定的：快速预览扩展只拿得到当前 `.md` 文件的读取权，无权读取旁边的 `i/` 或 `assets/` 目录。

为了不显示难看的 `[?]` 破图图标，妙言把它替换成一个带图片图标和文件名的暖灰胶囊。想连同本地图片一起看，直接双击用妙言打开即可，更多打开方式见 [Mac 上怎么打开 .md 文件](/zh/blog/open-md-file-mac/)。

## 快速预览失效时怎么排查

如果按空格还是看到纯文本源码或者一片空白，按下面三步查：

### 1. 确保应用启动过且扩展已开启

扩展必须先把应用放进「应用程序」目录并启动过一次，系统才会注册它。打开：

**系统设置 > 通用 > 登录项与扩展 > 快速预览**

确认已勾选 **MiaoYan Quick Look**。如果电脑里同时装了其他也带 Markdown 快速预览的应用，系统可能会优先调用另一家，关掉不需要的扩展即可。

### 2. 查看文件归属的 UTI 和已注册扩展

在终端里跑这两条只读命令：

```bash
mdls -name kMDItemContentType ~/path/to/note.md
qlmanage -m plugins | grep -i -E "markdown|miaoyan"
```

第一条会输出系统识别出的 UTI（通常是 `net.daringfireball.markdown`），第二条列出已注册的预览扩展。

### 3. 重置快速预览缓存

升级 macOS 或更新应用后，访达有时还会复用旧的纯文本缓存。重置并直接测试预览：

```bash
qlmanage -r
qlmanage -p ~/path/to/note.md
```

如果 `qlmanage -p` 已经能正常排版，而访达里还是纯文本，按住 `Option` 右键程序坞里的访达图标，点「重新开启」即可。

## 快速预览和其他阅读方式怎么选

| 场景 | 推荐方式 |
| --- | --- |
| 在访达里快速翻看 `.md` 不想开软件 | 访达空格快速预览 |
| 需要看 Mermaid、KaTeX 公式或保存自动刷新 | [Markdown 在线预览](/zh/tools/markdown-viewer/) 或 [Chrome](https://chromewebstore.google.com/detail/miaoyan-markdown-viewer-r/jfbhohfabjdpiinkigocnlgkhaopnaee) / [Edge](https://microsoftedge.microsoft.com/addons/detail/miaoyan-markdown-viewer-/bpglhpjabingekgeidcdngbadjlijnki) 扩展 |
| 需要编辑、搜索以及完整显示本地 `i/` 附图 | 妙言客户端（见 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/) 与 [本地优先的 Markdown 笔记](/zh/blog/local-first-markdown-notes/)） |

## 常见问题

### 按空格还是只显示原始 Markdown 文本怎么办？

先把妙言放进 `/Applications` 并打开一次，再到 **系统设置 > 通用 > 登录项与扩展 > 快速预览** 里确认已启用 MiaoYan Quick Look。若已启用，在终端执行 `qlmanage -r` 后重启访达。

### 为什么本地图片只显示一个文件名胶囊？

因为访达沙盒只授权快速预览扩展读取你选中的那一份 `.md` 文件，不授权读取旁边的图片目录。妙言用文件名胶囊替代破图占位。

### 快速预览会运行 JavaScript 或联网吗？

不会。`MiaoYanQuickLook` 输出的 HTML 不包含任何 JavaScript，语法高亮完全离线完成，不发起网络请求。

### 选中很大的 `.md` 文件按空格会卡死吗？

`PreviewProvider.swift` 把单次读取上限设在 5 MB，即使误选了超大日志或导出文件也不会拖垮访达。
