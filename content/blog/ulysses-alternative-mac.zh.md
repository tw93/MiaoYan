想离开 Ulysses，同时继续在 Mac、iPhone 和 iPad 上用原生应用写东西，最干净的做法是把 Ulysses 里的分组导出成标准 `.md` 文件，再交给直接读写普通文件夹的编辑器打开。妙言直接读取访达或 iCloud 云盘里的文件夹，跨苹果设备同步走你自己的云盘目录，不需要按月或按年付订阅费。代价也很清楚，拆合章节、字数目标、直接发往 WordPress 和生成 ePub 这几样会没有，换回来的是 `.md` 纯文本文件、通用的 GFM 语法、离线的公式和图表，以及 App Store 一次买断，Mac 版在 GitHub 上按 MIT 协议免费开源。文中关于 Ulysses 的说法都链到它自己的帮助页，2026 年 12 月 25 日逐条看过。

## Ulysses 真正强在哪些地方

有三样东西是普通文件夹编辑器很难照搬的：

**拆分和粘合章节**，Ulysses 不把文稿叫文件，叫 Sheet，在正文里点右键选 `Split Here…` 就能[把一章切成两张](https://help.ulysses.app/en_US/the-library/567894-sheets-groups)，在列表里多选几张可以 `Merge Sheets` 合回一篇，也可以 `Glue Sheets` 粘在一起，粘住的还是各自独立的几张，阅读和导出时当成一篇。

**写作目标和素材**，仪表盘可以给单张、分组或者整个项目设[字数目标和截稿日期](https://help.ulysses.app/en_US/the-dashboard/goals)，标成 Material 的考据草稿不算进统计和目标，导出时也会跳过。

**按样式导出和博客直发**，按 `⇧⌘P` 打开[导出](https://help.ulysses.app/en_US/export-publishing/export)，套一套样式就能生成 PDF、DOCX、HTML、ePub 或文本，[发布](https://help.ulysses.app/en_US/export-publishing/publishing)则是连图带标签直接送到 WordPress、Ghost、Medium 和 Micro.blog。

## 为什么不少人最后还是想搬出来

写技术博客、产品文档和要留很久的笔记，通常卡在下面三件事上：

**订阅一停就变成只读**，Ulysses 官网标价是[每月 $5.99 或每年 $39.99](https://ulysses.app/pricing/)，学生另有价格。订阅到期后应用会进入[只读模式](https://help.ulysses.app/en_US/subscription-synchronization/read-only-mode-what-does-that-mean)，旧稿都能看也都能导出，但不能新建也不能修改。

**稿子在资料库里，不在文件夹里**，Ulysses 在帮助页里说自己是[以资料库为中心的应用](https://help.ulysses.app/en_US/the-library/external-folders)，iCloud 和我的 Mac 两个分区里的内容都存在这个库里，用的是它自己的格式。想要一个访达能打开、`rg` 能搜、Git 能管的文件夹，得另外加一个外部文件夹。

**默认方言 Markdown XL 和主流工具脱节**，Ulysses 原生资料库用的不是 CommonMark 或 GFM，而是它自己扩充的 [Markdown XL](https://help.ulysses.app/en_US/dive-into-editing/markdown-xl)，高亮写成双冒号 `::文字::`，待删删除线写成双竖线 `||文字||`，行内批注写成双加号 `++批注++`，整段批注在行首加 `%%`，气泡注解写成花括号 `{文字}`，插图和脚注靠敲 `(img)` 和 `(fn)` 触发。把这套源码直接贴进 GitHub、静态博客生成器或其他 Markdown 编辑器，满屏都会露出无法解析的符号。

## 把文稿从 Ulysses 完整导成标准 Markdown

订阅过期了也能把所有存稿导出来。动手前先新建一个空目录存放导出结果，不动原来的资料库。

### 路径一，直接导出，订阅过期了也能用

1. 在访达里新建一个空文件夹，比如 `~/Documents/UlyssesExport`，里面按 Ulysses 的分组各建一个子文件夹。
2. 在 Ulysses 里选中一个分组的文稿，按住 `⇧` 可以多选，再按 `⇧⌘P`。
3. 选 `Text`，只有文字的导成 `Markdown`，带图片的导成 `TextBundle`，它的[导出说明](https://help.ulysses.app/en_US/export-publishing/export)写着两种都会保留 Markdown 格式，TextBundle 还能把图片带上。
4. 存进对应的子文件夹，先打开看一眼再导下一组，确认多张文稿是合成了一个文件还是各自分开。

`.textbundle` 本质上是一个文件夹，里面是正文和装图片的 `assets/`，访达里要是显示成一个文件，点右键选显示包内容就能看到。

### 路径二，订阅还在的时候用外部文件夹

在 `Ulysses > Settings > Sidebar` 里打开 `External Folders`，点 `Add Folder…` 选中刚才的空文件夹，这里[默认就存成 Markdown](https://help.ulysses.app/en_US/the-library/external-folders)，后缀可以选 `.md`，放进去的文稿就是普通文件，访达和别的应用都能打开。同一页也列了 Markdown 文件存不下的东西，本地图片、附带的笔记、单张文稿的目标，还有批注、注解和高亮。先搬一个小分组和原稿对一遍，因为 Ulysses 不会自动备份外部文件夹。

## 用 rg 和 sed 顺手清理残留的 Markdown XL 标记

大部分导出样式会去掉批注类的标记，要是直接复制过 Markdown XL 原文，或者用了保留修订标记的样式，先在访达里按 `⌘D` 复制一份文件夹留底，再用 `ripgrep` 扫一眼还有哪些残留：

```bash
cd ~/Documents/UlyssesExport
rg -n --glob '*.md' '(::[^:\n]+::|\|\|[^|\n]+\|\||\+\+[^+\n]+\+\+|^%%)' .
```

先把匹配到的行看一遍，代码里的 `a::b` 和高亮长得一样，确认没有误伤以后，避开以 `|` 开头的 Markdown 表格行（`/^[^|]/`），一条命令就能把双冒号高亮 `::文字::` 换成妙言和 Obsidian 通用的 `==文字==`，把双竖线 `||文字||` 换成 GFM 标准删除线 `~~文字~~`，再把行内批注 `++文字++` 转成预览自动隐藏的 HTML 注释：

```bash
find . -name '*.md' -exec sed -i '' -E \
  -e 's/::([^:]+)::/==\1==/g' \
  -e '/^[^|]/s/\|\|([^|]+)\|\|/~~\1~~/g' \
  -e 's/\+\+([^+]+)\+\+/<!-- \1 -->/g' {} +
```

用 TextBundle 或 `.textpack` 导出的图文笔记，Mac 版妙言从 V4.19 起支持通过「文件 > 导入」直接导入 `.textbundle`、`.textpack` 和解压后的目录，自动把 `assets/` 图片收进 `i/` 并改写链接；如果要顺手清理从 Notion、Roam 或 Obsidian 导出的其他旧笔记，也可以用网页端的 [笔记转标准 Markdown 清理工具](/zh/tools/notes-to-markdown/)。

## 在妙言里打开同一份文件夹

清理完之后，切进妙言只要改一下目录路径：

1. 把整理好的文件夹放到长期存放的位置，需要多端同步就放进 `iCloud 云盘/MiaoYan`，只在单台 Mac 上写就放在 `~/Documents/Notes`。
2. 打开 Mac 版妙言，按 `⌘,` 打开设置，在通用页找到笔记位置，点更改选中刚才的文件夹，再点同一行出现的重新启动。
3. iPhone 和 iPad 从 App Store 装好妙言后，登录同一个 iCloud 账号就会直接打开 `iCloud 云盘` 里的这个目录，或者在文件 App 里手动选它。

| 对比维度 | Ulysses | 妙言 |
| --- | --- | --- |
| 付费方式 | 按月（$5.99）或按年（$39.99）订阅，停订后只读 | Mac 版在 [GitHub](https://github.com/tw93/MiaoYan) 与 Homebrew 以 MIT 开源免费；[App Store](https://apps.apple.com/app/id6759252269) 免费阅读并试写 5 篇，¥88（$12.99）一次买断通用 Mac、iPhone、iPad |
| 默认存储结构 | 自己的资料库，可以另加外部文件夹 | 访达或 iCloud 云盘里看得见的普通 `.md` 文件 |
| 标记语言 | Markdown XL（`::`、`||`、`++`、`(img)`） | CommonMark + GFM + `==高亮==`、内联脚注、`[[双向链接]]` |
| 公式与技术图表 | 公式用 `$$` 写 [LaTeX](https://help.ulysses.app/en_US/dive-into-editing/writing-equations)，帮助页没有图表语法 | 离线内置 KaTeX 0.16.47（含 `mhchem`）、Mermaid、Markmap、PlantUML |
| 写作辅助 | 拆合粘合纸张、每日字数进度环 | 三栏目录（`⌘1`、`⌘2`）、简介面板字数与阅读时长、`---` 幻灯片演示 |
| 导出渠道 | PDF、DOCX、ePub、HTML、文本，直发博客 | Word、PDF、HTML、整页长图、PPT PDF，没有 ePub |

[[figure:miaoyan-split-zh|妙言 Mac 版，左边是文件夹和笔记列表，中间是 Markdown 源码，右边是渲染后的页面。|妙言 Mac 版，左边是文件夹和笔记列表，中间写源码，右边同步显示渲染后的页面。]]

三栏布局和 Ulysses 差不多，`⌘1` 收起文件夹栏，`⌘2` 收起笔记列表，`⌘\` 在 Mac 和 iPad 上都能打开左右同步滚动的分栏实时预览；在 Mac 上写到一半拿起旁边的 iPhone 或 iPad，系统接力（Handoff）会直接跳到刚才那篇笔记的同一位置，置顶状态也会跟着 iCloud 走。点开右上角的简介面板能直接看字数、字符、段落、预计阅读时长和所有链向当前笔记的反向链接。出版社要 `.docx` 的时候，文件 > 导出 > Word 会写出标题、表格和公式都能接着改的文档，要套固定模板就看 [Markdown 转 Word](/zh/blog/markdown-to-word/) 里 Pandoc 的做法。

## 什么时候留在 Ulysses 更合适

要是你手头在写几十万字的小说或非虚构书稿，每天都要把长章拆成小场景调顺序再粘起来通读，或者每周都要导出带封面的 ePub、直发 Ghost 和 WordPress，留在 Ulysses 更省事。反过来，如果你不想为了改自己的旧文稿年年续费，希望每篇笔记都是访达里干干净净的 `.md` 文件，平时还要画 Mermaid 图、用双链，换成纯文件会踏实很多。更多编辑器横向取舍见 [Mac 上怎么选 Markdown 编辑器](/zh/blog/markdown-editor-for-mac/)、[Mac 上的 Bear 替代品](/zh/blog/bear-alternative-mac/) 与 [本地优先的 Markdown 笔记怎么管](/zh/blog/local-first-markdown-notes/)。

妙言 Mac 版在 [GitHub](https://github.com/tw93/MiaoYan) 与 `brew install --cask miaoyan` 免费开源，[App Store](https://apps.apple.com/app/id6759252269) 版支持免费阅读并试写 5 篇，¥88（美区 $12.99）一次买断永久覆盖 Mac、iPhone 和 iPad，无订阅。

## 常见问题

### Ulysses 订阅到期以后还能把笔记导出来吗？

可以，Ulysses 写明[只读模式](https://help.ulysses.app/en_US/subscription-synchronization/read-only-mode-what-does-that-mean)下能看所有已有内容，也能导出成任何一种它支持的格式，锁住的是新建和编辑。

### 为什么不干脆留在 Ulysses 里只用它的外部文件夹？

订阅一直续着就可以，只读模式下外部文件夹里的稿子一样不能改。另外存成 Markdown 的外部文件[放不了本地图片、高亮、批注和注解](https://help.ulysses.app/en_US/the-library/external-folders)，Ulysses 也不会自动备份它们。

### Ulysses 里的关键词（Keywords）搬到妙言怎么管？

妙言认正文里的 `#标签` 和 front matter 里的 `tags`，在搜索框输入 `#关键词` 就能跨文件夹筛出笔记。先看一篇导出的稿子有没有带上关键词，没有就自己补进 front matter。

### 妙言有打字机滚动吗？

没有。想排除干扰专心码字时，按 `⌘1` 和 `⌘2` 收起左侧两栏只留单栏编辑区，需要边写边核对排版就按 `⌘\` 打开分栏预览。
