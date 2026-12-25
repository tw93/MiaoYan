写学术论文、毕业论文或长篇技术报告时，可以把结构、正文、`$...$` 与 `$$...$$` 公式、`\ce{}` 化学式、`[^id]` 脚注以及 `[@key]` 引用键统一写在纯文本 Markdown 里，定稿外发时再交给 Pandoc 的 `--citeproc` 读取 `.bib` 文献库和 `.csl` 样式表，一键编译成带标准参考文献的 `.docx` 或 PDF。把起草和排版拆开之后，原稿在本地阅读清爽，放进 Git 做版本比对时每一句改动都一清二楚，导师要看 Word 修订稿或者期刊要收排版整洁的 PDF 都能从同一份源文件出。边界也很明确，一旦进入双栏会议模板（`.cls`）终稿微调、跨栏浮动体精确卡页数，或者大量定理引理自动交叉编号的阶段，直接换回原生 LaTeX 或 Typst 会省力得多。

## 起草与排版分工是怎么跑通的

第一稿直接钻进 LaTeX 里写，满屏的 `\emph{}`、`\cite{}`、`\begin{itemize}` 和导言区宏包很容易打断推敲逻辑的节奏；直接用 Word 起草，文件又变成了打包压缩的二进制 XML，放进 Git 没法逐行看 diff，几千字改下来很难追回上周删掉的某段推导。

用 Markdown 配 Pandoc 走的是两段式流水线：

1. **本地沉浸起草与实时核对**，手稿就是与 `refs.bib`、`ieee.csl` 放在同一个文件夹里的普通 `.md` 文件（长篇学位论文可以一章一个 `.md`）。在妙言里按 `⌘\` 开启分栏编辑预览，底层的 `cmark-gfm` 和内置离线的 KaTeX `0.16.47` 会实时渲染各级标题、表格、数学与化学公式、脚注和流程图，左右两栏按源码行号同步滚动。
2. **文献注入与目标格式编译**，需要发给合作者审阅或生成投稿文件时，Pandoc 解析同一份 `.md` 语法树，调用内置的 Citeproc 引擎对照 `refs.bib` 和 `.csl` 样式文件，把正文里的 `[@key]` 全部替换成 `[1]` 数字角标或 `(Knuth, 1984)` 作者年份格式，并在文末自动排好参考文献表，最后输出带原生样式的 `.docx`（公式自动转为可编辑的 Word OMML 公式）或者经由 `xelatex`、`typst` 引擎生成 PDF。

## 用 BibTeX 和 CSL 管理文献引用

在手稿最顶部的 YAML front matter 里写好标题、作者、`bibliography` 文献库路径和 `csl` 引用样式文件：

```markdown
---
title: "复制日志压缩的尾延迟上界分析"
author: "陈林"
bibliography: refs.bib
csl: ieee.csl
---

## 引言

早期的共识协议给出了稳态负载下的延迟上界 [@lamport1998; @ongaro2014, pp. 4-6]。@knuth1984 [ch. 3] 分析了底层哈希表扩容代价，近期实测进一步压低了抖动方差 [-@chen2025]。
```

[Pandoc 的引用标记](https://pandoc.org/MANUAL.html#citation-syntax)基本覆盖了学术写作里的四种高频句式：括号内单条或多条合并加页码定位写 `[@lamport1998; @ongaro2014, pp. 4-6]`，作者名字直接做句子主语的叙述式引用写 `@knuth1984 [ch. 3]`，前文刚提过作者名字只想补年份编号时加减号写 `[-@chen2025]`；参考文献默认生成在全文末尾，想放到附录之前只需在正文里留一个 `::: {#refs}` 块。

平时用 Zotero 管文献的话，装上 [Better BibTeX 插件](https://retorque.re/zotero-better-bibtex/exporting/auto/)就能把某个分类自动同步导出成项目目录里的 `refs.bib`。投稿被拒需要从作者年份制的 `apa.csl` 改成数字顺序制的 `ieee.csl` 或 `nature.csl`（直接去 Zotero Style Repository 下载），只要改掉 front matter 里 `csl:` 那一行再重跑一次构建就行，不用去正文里改几十处引用宏。妙言在预览和导出时会自动隐藏开头的 YAML front matter，同时把 `[@lamport1998]` 原样留在预览正文里，边写边核对引用键有没有拼错反而一目了然。

## 在妙言里起草时直接能用的公式、脚注与字数统计

真正动笔的几百个小时里，顺不顺手全看公式预览、注释核对和字数把控这几件小事。

### 离线数学公式与化学反应式

妙言在应用包内直接内置了 KaTeX `0.16.47` 和 `mhchem` 化学扩展，不联网也能在预览区和幻灯片模式里实时渲染数学推导、化学方程式与物理单位：

```markdown
阿伦尼乌斯速率常数 $k = A e^{-E_a / (RT)}$ 描述了 $\pu{298.15 K}$ 下 $\ce{2NO2 <=> N2O4}$ 的平衡过程：

$$
\begin{aligned}
\ln k &= \ln A - \frac{E_a}{R} \cdot \frac{1}{T} \tag{1}
\end{aligned}
$$
```

美元符号定界符（`$...$` 与 `$$...$$`）在任何时候都会按公式渲染；如果整篇笔记没用美元符号公式，LaTeX 原生的 `\(...\)` 和 `\[...\]` 也会启用渲染，而在已经写了 `$...$` 公式的笔记里，`\[1\]` 会退回普通转义字符，避免把正文里的方括号文献标号误吞成公式。行间公式里可以用 `\tag{1}` 手动编号，万一某个 `\ce{}` 或复杂宏写错了，只有那一条保持源码显示，不会拖垮整页预览，更多符号细节见 [Markdown 里写 LaTeX 公式](/zh/blog/latex-math-in-markdown/)。

### 命名脚注与行内悬浮气泡

写人文社科长注或补充实验条件时，用 `[^archive]` 这样的命名脚注比纯数字省心得多，中间插删段落完全不用重排编号，后续段落缩进四个空格还能写出多段长脚注。

在 Mac 版妙言预览区以及 iPhone、iPad 阅读视图里，直接点击正文右上角的脚注标号，引用位置正下方会立刻弹出一个干净的悬浮气泡展示脚注内容，核对出处时视线不用跳到几十页底部再翻回来；按 `Esc` 或继续滚动页面气泡就会收起，Mac 上按住 `Option` 再点标号则会直接滚到文末的脚注列表，各渲染器的兼容规则见 [Markdown 脚注怎么写，哪里能渲染](/zh/blog/markdown-footnotes/)。

### 自动剥离 front matter 的字数与字符统计

投期刊摘要或写基金申请书经常卡死字数上限，Mac 上按 `⌥⌘I` 打开“显示简介”（iPhone 和 iPad 上点开“笔记信息”），妙言会先剥掉开头的 YAML front matter 并跳过 Markdown 语法标记，再统计字数（每个中日韩汉字计 1，连续拉丁字母或数字单词计 1）、非换行字符数、段落数以及按每分钟 300 字折算的阅读时长，`refs.bib` 路径和元数据键值不会掺进正文统计里添乱。遇到实验流程或方法分类图，直接敲 `/mermaid` 或 `/markmap` 加 `Tab` 就能离线画出图表，节点里面同样支持内嵌 KaTeX 公式。

## 编译成合作者要的 Word 或投稿要的 PDF

导师或合作者习惯在 Word 里开“修订”写批注时，在笔记所在目录跑一条 Pandoc 命令就能出稿：

```bash
sed 's#](/i/#](i/#g' paper.md | \
  pandoc --citeproc --reference-doc=custom-reference.docx -o paper.docx
```

前面那句 `sed` 是为了把妙言粘贴本地图片生成的 `/i/figure.png` 改成相对路径 `i/figure.png`，防止 Pandoc 把开头的斜杠当成磁盘根目录而漏图。由于 front matter 里已经指定了 `bibliography` 和 `csl`，`--citeproc` 会自动填好正文引用和文末文献表，所有 `$...$` 公式也会转成 Word 原生可编辑的 OMML 公式；中英文字体和页边距在 `custom-reference.docx` 里配一次就能长期复用，具体配法见 [Markdown 转 Word：Pandoc 与妙言导出](/zh/blog/markdown-to-word/)。

如果手头只是某一节不含 `.bib` 引用键的阶段性初稿，懒得打开终端，也可以直接把 `.md` 文件拖进妙言网页端的 [Markdown 转 Word](/zh/tools/markdown-to-word/) 在线工具，浏览器会在本地把各级标题、表格、两倍清晰度的 Mermaid 图以及可编辑的 Word 公式直接打包成 `.docx`，内容不会上传服务器。

需要导出单栏预印本或学位论文草稿 PDF 时，用 `xelatex` 配好中文字体，或者改用无需安装庞大 TeX Live 的 `typst` 引擎：

```bash
sed 's#](/i/#](i/#g' paper.md | \
  pandoc --citeproc --pdf-engine=xelatex \
  -V CJKmainfont="Songti SC" -V papersize=a4 -V geometry:margin=25mm -o paper.pdf
```

平时组会讲义或读书笔记不涉及 `.bib` 自动文献表的话，直接点妙言菜单文件 > 导出 > PDF就能印出干净的文档，国内是 A4，对比和分页技巧见[在 Mac 上把 Markdown 转成 PDF](/zh/blog/markdown-to-pdf-mac/)。

## 什么时候该老老实实换回原生 LaTeX 或 Typst

遇到下面三类排版硬需求，别在 Markdown 里硬拗，直接上 LaTeX 或 Typst 更省时间：

- 计算机、物理和数学领域常用的 `IEEEtran`、`acmart`、`revtex4-2` 等官方 `.cls` 模板，以及必须上传编译通过的 `.tex` 源码包的 arXiv 投稿，从头用 LaTeX 写（或者在初稿定型后用 Pandoc 导出一次 `.tex` 再接手精修）最稳妥。
- 双栏论文里把宽表格跨两栏置顶（`table*`）、精细控制多张子图并排（`subcaption`），或者截稿前两小时为了不超 8 页上限微调行距与浮动体间距，Markdown 隔了一层转换很难精准控制。
- 原生 LaTeX（`amsthm` 配 `cleveref`）和 Typst 天生就擅长维护全书统一的定理、引理与图表编号，而在 Markdown 里得额外装 `pandoc-crossref` 这类外部过滤器才能凑齐。

妙言 Mac 版在 [GitHub](https://github.com/tw93/MiaoYan) 开源，[App Store](https://apps.apple.com/app/id6759252269) 版本覆盖 Mac、iPhone 和 iPad。

## 常见报错与排查办法

1. 导出的文档里引用原样留下 `[@knuth1984]`，说明命令行[漏写了](https://pandoc.org/MANUAL.html#option--citeproc) `--citeproc` 参数；变成加粗问号 `(**knuth1984?)` 说明 Citeproc 已经跑了，但 `refs.bib` 里找不到这个键，检查大小写拼写或确认 Zotero 已经重新导出了最新 `.bib` 文件。
2. 妙言预览区允许超宽的 `$$...$$` 公式在各自容器里横向滚动，但纸面和 PDF 没有滚动条，导出前记得用 `\begin{aligned} ... \end{aligned}` 在等号处手动折行，避免右边被截断。
3. 裸写的 `\begin{align}` 在妙言预览里会变成普通文字，因为数学预处理器只识别 `$...$`、`$$...$$`、`\(...\)` 和 `\[...\]` 四对定界符，把多行对齐统一写成包在 `$$...$$` 里面的 `aligned` 环境，妙言预览和 Pandoc 编译两边都能稳稳兼容。
4. Pandoc 默认把 ```` ```mermaid ```` 当成代码围栏处理，不装 Lua 过滤器不会自己画图；需要走 Pandoc 出终稿时先把图导出成 PNG 或 SVG 引用，或者直接用妙言内置的 PDF 导出、网页端 [Markdown 转 PDF](/zh/tools/markdown-to-pdf/) 与 [Markdown 转 Word](/zh/tools/markdown-to-word/) 工具，这些入口都会自动把 Mermaid 渲染成清晰图片。

统计论文或投稿正文字数时，可以用 [Markdown 字数统计](/zh/tools/markdown-word-counter/)，默认排除 YAML Frontmatter 和代码块。

## 常见问题

### 十几章的硕博学位论文怎么拆文件最好管？

在同一个文件夹下按章节存成 `01-intro.md`、`02-methods.md` 这样带序号的文件，平时在妙言里单章切换和实时预览飞快；编译整本论文时按顺序喂给同一条命令 `pandoc metadata.yaml 01-intro.md 02-methods.md --citeproc -o thesis.pdf`，跨章编号和文末总参考文献表会自动合并计算。

### Pandoc 或妙言在线工具转出来的 Word 公式，合作者能直接双击改吗？

能，Pandoc 的 `.docx` 生成器和妙言网页端的 Markdown 转 Word 工具输出的都是 Word 原生的 OMML 公式对象，不是死图片，合作者在 Word 里点进分子、积分号或上下标就能直接改符号。

### 手稿里写了 `\ce{}` 化学方程式，走 Pandoc 加 `xelatex` 编译报错怎么办？

妙言预览和网页端工具内置了 `mhchem` 所以开箱即用，而原生 LaTeX 编译需要在导言区加载宏包；在 `.md` 顶部的 YAML front matter 里加一行 `header-includes: ["\\usepackage[version=4]{mhchem}"]`，`xelatex` 就能正常识别 `\ce` 和 `\pu` 了。

### 导师只在 Word 上开了修订改完发回来，怎么同步回 `.md` 原稿？

看着 Word 修订栏把采纳的文字改动手动合回本地 `.md` 主稿（改动多时也可以用 `pandoc revised.docx -t markdown` 导出一份临时文本和旧版比 diff），始终让 `.md` 和 `.bib` 保持唯一主源文件，下一轮改完再重新生成新的 `.docx` 发出去。
