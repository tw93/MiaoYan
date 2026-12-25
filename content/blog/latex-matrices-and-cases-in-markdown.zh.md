在 Markdown 里写矩阵、分段函数和多行推导，做法是把环境包进上下各占一行的 `$$...$$` 块级公式，列与列之间用 `&` 隔开，每一行末尾用 `\\` 换行。根据外侧括号选 `pmatrix`、`bmatrix`、`vmatrix` 或 `cases`，长式拆行用 `aligned`，嵌在句子中间的小矩阵改用 `smallmatrix`。平时写这类公式报错或者整块塌成一行，问题多半不出在 LaTeX 语法本身，而是普通 Markdown 解析器在交给 KaTeX 之前先按转义规则吃掉了一个反斜杠，或者裸写的 `\begin{align}` 没套定界符直接落进了正文。

## 矩阵环境该选哪一种括号

[KaTeX](https://katex.org/docs/supported.html) 直接内置了 `amsmath` 的六种标准矩阵环境，默认把每一列居中对齐，并且根据网格高度自动伸缩外侧括号，写普通矩阵时不用自己手敲 `\left` 和 `\right`。

```markdown
$$
A = \begin{pmatrix}
1 & 2 & 3 \\
0 & -1 & 4
\end{pmatrix},
\qquad
\det(A^\top A) = \begin{vmatrix}
1 & 2 \\
2 & 21
\end{vmatrix}
$$
```

| 环境名 | 外侧定界符 | 常见用途 |
| :--- | :--- | :--- |
| `matrix` | 无括号 | 裸网格，或自己在外层套 `\left` 与 `\right` |
| `pmatrix` | 圆括号 `( )` | 向量、雅可比矩阵、线性变换矩阵 |
| `bmatrix` | 方括号 `[ ]` | 线性代数讲义、状态空间矩阵 |
| `Bmatrix` | 花括号 `{ }` | 元组集合或带花括号的阵列 |
| `vmatrix` | 单竖线 | 行列式 |
| `Vmatrix` | 双竖线 | 矩阵范数 |

矩阵里同时有正数和负数时，居中对齐会让负号把数字往右顶，整列看着歪斜。KaTeX 支持 `mathtools` 里的[带星号变体](https://katex.org/docs/supported.html)（`matrix*`、`pmatrix*`、`bmatrix*`、`Bmatrix*`、`vmatrix*`、`Vmatrix*`），后面紧跟一个可选的 `[l]`、`[c]` 或 `[r]` 就能统一改成右对齐，让个位数和负号各归各位：

```markdown
$$
R = \begin{bmatrix*}[r]
1 & -2 & 14 \\
0 & 3 & -5 \\
-10 & 0 & 1
\end{bmatrix*}
$$
```

写 $n \times n$ 符号矩阵时，横向省略用 `\cdots`，纵向用 `\vdots`，主对角线用 `\ddots`，完整的点号与括号命令可以查 [LaTeX 数学符号速查](/zh/blog/latex-math-symbols/)。

如果在一段文字中间直接塞进 `$ \begin{pmatrix} ... \end{pmatrix} $`，行距会被上下两行数字硬生生撑开一截。行内夹带 $2 \times 2$ 小矩阵时改用 `smallmatrix`，它本身不带括号，自己在外面配一对紧凑定界符就行：

```markdown
旋转矩阵 $\bigl(\begin{smallmatrix} \cos\theta & -\sin\theta \\ \sin\theta & \cos\theta \end{smallmatrix}\bigr)$ 保持欧氏长度不变。
```

## 用 array 画增广矩阵与分块虚线

上面那组 `matrix` 环境画不出列与列之间的竖线，也画不出分块用的横线。写线性方程组消元步骤或者分块矩阵时，要换成 `array`，外层自己包上 `\left[` 和 `\right]`（圆括号就换 `\left(` 和 `\right)`）。

```markdown
$$
\left[\begin{array}{cc|c}
2 & -1 & 3 \\
1 & 4 & 10
\end{array}\right]
\qquad
\left[\begin{array}{cc:c}
I_2 & 0 & b_1 \\
\hdashline
0 & 1 & b_2
\end{array}\right]
$$
```

`\begin{array}` 后面的花括号按列声明对齐方式（`l`、`c`、`r`），字母之间插 `|` 画实线竖线，插 `:` 画虚线竖线，行首写 `\hline` 画实线横线，写 `\hdashline` 画虚线横线，这四个命令在 KaTeX 0.16.47 里都能直接渲染。

把带竖线的公式塞进 GFM 管道表格时有一个细节要留心，没做公式遮蔽的解析器会先把 `|` 当成单元格分隔符劈开。妙言在解析表格前已经把公式里的竖线遮蔽起来了，如果笔记还要发到别的纯 GFM 环境，尽量把 `array` 放在表格外面的独立 `$$` 块里，行内单竖线改写 `\vert`。

## 用 cases、dcases 和 rcases 写分段函数

分段函数最顺手的是 `cases`，它会在左侧画一个自适应高度的花括号，里面分成两列左对齐，左边放表达式，右边在 `&` 后面写成立条件。

```markdown
$$
\operatorname{ReLU}(x) = \begin{cases}
x & \text{当 } x > 0, \\
0 & \text{其他情况。}
\end{cases}
$$
```

条件那一列里的中文或英文说明用 `\text{...}` 包起来，像英文 `\text{if } x > 0` 记得把 `if` 后面的空格留在花括号里面，不包 `\text` 的话，拉丁字母会被排成粘连在一起的斜体变量乘积。

标准 `cases` 默认按行内紧凑样式（`\textstyle`）排每一行，写多项式刚好，碰到分式、求和或积分时上下分子分母就会缩得很小。不想把每个 `\frac` 都手动改成 `\dfrac`，直接把环境名换成 `dcases`，每一行都会自动切回完整的块级大小（`\displaystyle`）：

```markdown
$$
f(x) = \begin{dcases}
\frac{\sin x}{x} & x \neq 0, \\
1 & x = 0.
\end{dcases}
$$
```

要是想把大括号放在右边、收拢几条并联条件再推出后面的结论，KaTeX 还支持 `rcases`：

```markdown
$$
\begin{rcases}
x = r \cos\theta \\
y = r \sin\theta
\end{rcases}
\implies x^2 + y^2 = r^2
$$
```

## 多行推导：aligned、gathered 与 align 的差别

一行写不下的长公式或者连续几步的化简，包在 `$$...$$` 里用 `aligned` 对齐最稳妥。写的时候把对齐锚点 `&` 放在等号或不等号的左边（写成 `&=`、`&\le`），不要放在等号右边，因为 TeX 只有看到 `&` 在关系符前面时，才会在等号右侧留出标准的关系符间距。

```markdown
$$
\begin{aligned}
\mathcal{L}(\theta) &= \frac{1}{n} \sum_{i=1}^{n} (y_i - X_i \theta)^2 \\[4pt]
&= \frac{1}{n} (y - X\theta)^\top (y - X\theta)
\end{aligned}
$$
```

上下两行都带分式或转置上标、挤得太近时，在换行符后面加一段长度（比如 `\\[4pt]` 或 `\\[0.4em]`）就能拉开行距。如果只是把几条公式居中叠在一起、不需要按等号对齐，把 `aligned` 换成 `gathered` 即可。

平时写 LaTeX 论文的人常习惯直接敲 `\begin{align}...\end{align}`，但在 Markdown 笔记里，`$$` 套 `aligned` 比 `align` 省心很多，主要差在两件事上：

**定界符识别范围不同**，KaTeX 独立的 `auto-render` 脚本默认认裸写的 `\begin{align}`，可绝大多数 Markdown 工具都要靠明确的数学定界符来切分正文和公式。妙言的预处理与预览只认 `$$...$$`、`$...$`、`\[...\]` 和 `\(...\)` 四对定界符，GitHub 的 MathJax 同样要求块级公式包在 `$$...$$` 里，定界符的完整规则见 [Markdown 里写 LaTeX 公式](/zh/blog/latex-math-in-markdown/)。用 `$$` 包住 `aligned`，同一份文件放进妙言、GitHub、Obsidian、Pandoc 都能原样跑通。

**自动编号和 `\tag{}` 行为不同**，在 `$$...$$` 内部写 KaTeX 的 `align` 环境时，样式表会通过 `katexEqnNo` 计数器给每一行右侧自动标上 `(1)`、`(2)`（`align*` 不标号，单行取消标号用 `\notag` 或 `\nonumber`）。`aligned` 则属于子公式环境，既不会自动编号，也能跟在 `Z = \begin{aligned}...\end{aligned}` 这样的外部前缀后面，整个 `$$` 块最多只接受一个 `\tag{1}`；如果在 `aligned` 里塞进两个 `\tag`，KaTeX 会直接报 `Multiple \tag` 解析错误，需要每行单独标 `\tag{1a}`、`\tag{1b}` 时，换成包在 `$$...$$` 里的 `\begin{align*}...\end{align*}` 就好。

## 为什么双反斜杠在普通 Markdown 解析器里会失效

在 Markdown 里写矩阵和 `cases` 最常栽的跟头，是明明敲了三行公式，渲染出来却全挤成了一行。

根源出在 Markdown 解析和 TeX 排版的先后顺序上。按 [CommonMark 规范](https://spec.commonmark.org/0.31.2/#backslash-escapes)，反斜杠跟在任何 ASCII 标点前面都算转义，所以原文里的 `\\` 经过普通 Markdown 解析器后会脱掉一层，变成单个 `\` 写进 HTML。等后面的 KaTeX 或 MathJax 接手时，`\` 后面跟空格或换行在 TeX 里只是一个普通词间空格，根本不再是换行命令 `\\`，三行矩阵自然就拼成了一行。以前在没有公式保护的静态博客或网页解析器上，大家只能每行末尾敲四个反斜杠 `\\\\`，让 Markdown 先吃掉一半，剩两个交给 TeX，或者靠把 `$$` 单独成行去碰解析器的块级豁免规则。

妙言不需要敲 `\\\\`，在交给 `cmark-gfm` 解析之前，应用里的 `protectMarkdownMath` 预处理会先一步扫出代码块和行内代码，再定位成对闭合的数学定界符，把公式里的字符编码保护起来，让 `\\`、`\{`、`}`、`_` 和 `|` 绕过 Markdown 的转义与斜体规则原样抵达 KaTeX；同时给公式内部的换行打上标记，不管你在设置（`⌘,`）的编辑器页里把“换行方式”设成“每次换行”还是“GitHub 风格”，多行矩阵和分段函数排出来都完全一致。

从 V4.12.0 起，妙言在 Mac、iPhone 和 iPad 里离线内置了 KaTeX 0.16.47，超出正文宽度的宽矩阵会在自己的容器里左右滑动，不会被页面边缘硬截断；只有打印和导出 PDF 没法滑动，导出前记得先把超宽推导用 `aligned` 拆行。手头没装客户端时，可以把公式贴进在线的 [LaTeX 公式编辑器](/zh/tools/latex-equation-editor/) 或 [Markdown 在线预览](/zh/tools/markdown-viewer/) 直接看排版效果，要是交作业或写材料得交 `.docx`，丢进 [Markdown 转 Word](/zh/tools/markdown-to-word/) 就能把 KaTeX 生成的 MathML 直接转成 Word 原生可点击修改的公式对象，不会糊成死图片。妙言可在 [App Store](https://apps.apple.com/app/id6759252269) 一次购买覆盖 Mac、iPhone 和 iPad，Mac 版源码开源在 [GitHub](https://github.com/tw93/MiaoYan)。

## 常见问题

### 为什么我写的矩阵所有行都挤成了一行？

先看每行末尾是不是只写了一个 `\`，LaTeX 矩阵换行需要双反斜杠 `\\`。如果已经写了 `\\` 还是挤成一行，说明当前用的解析器没做公式保护，在进 KaTeX 之前把 `\\` 转义成了 `\`；在妙言里 `\\` 会自动保留，换到没做保护的解析器时，让上下两个 `$$` 各自独立成行并在块外空一行，或者试一下 `\\\\`。

### 为什么不加 `$$` 直接写 `\begin{align}` 只显示纯文本？

Markdown 解析器只把成对定界符包住的区域当成公式保护并交给渲染脚本，裸写的 `\begin{align}` 会被当成普通段落。把 `\begin{aligned}...\end{aligned}`（或 `\begin{align*}...\end{align*}`）上下用单独成行的 `$$` 包起来即可。

### 矩阵里有负数时怎么让每一列靠右对齐？

改用带星号的矩阵环境并在后面加上 `[r]`，比如 `\begin{bmatrix*}[r] ... \end{bmatrix*}` 或 `\begin{pmatrix*}[r] ... \end{pmatrix*}`；如果不同列需要不同的对齐方向，就换成 `\left[\begin{array}{lcr} ... \end{array}\right]` 逐列指定。

### 为什么在 `aligned` 里写两个 `\tag` 会报错？

`aligned` 生成的是单个数学子公式，外层的 `$$...$$` 整块只能挂一个 `\tag{...}`，写两个就会触发 KaTeX 的 `Multiple \tag` 报错。需要给同一块里的多行分别标上 `\tag{1a}` 和 `\tag{1b}` 时，把里面的 `aligned` 换成 `align*` 即可。
