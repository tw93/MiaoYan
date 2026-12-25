在 Markdown 里画状态机，做法是在语言名为 `mermaid` 的围栏代码块第一行写 `stateDiagram-v2`，后面用 `-->` 连接各个状态，起止位置都用 `[*]` 表示。不带后缀的 `stateDiagram` 在现在的 Mermaid 里画出来是一样的，写 `stateDiagram-v2` 只是对老版本更稳妥。状态图适合画单个对象在不同事件下切换生命周期，比如订单流转、连接重连或任务队列，跨模块的先后步骤则更适合用 [Mermaid 流程图](/zh/blog/mermaid-flowchart/)；文中的示例都可以直接点进 [Mermaid 在线编辑器](/zh/tools/mermaid-editor/) 修改并导出 SVG 或 PNG，其他图种总览见 [Markdown 里画 Mermaid 图](/zh/blog/mermaid-diagrams-in-markdown/)。

## 最小的状态图，以及 `-v2` 是什么意思

````markdown
```mermaid
stateDiagram-v2
    state "草稿" as Draft
    state "审阅中" as Review
    state "已发布" as Published
    [*] --> Draft
    Draft --> Review : 提交审阅
    Review --> Draft : 退回修改
    Review --> Published : 审核通过
    Published --> [*]
```
````

每一条连线声明一次状态迁移，纯英文单个词的状态名第一次出现时就会自动创建，带中文、空格或标点的名字像上面这样先用 `state "显示文字" as id` 声明短代号，后面连线只写 `Draft`、`Review` 这种代号，整段代码会干净很多。`[*]` 同时承担起点和终点两个角色，放在 `-->` 左边画成实心黑圆点，放在 `-->` 右边画成带外圈的终止圆点，不用记两套符号。

从别处抄代码时两种写法都会碰到，[Mermaid 官方文档](https://mermaid.js.org/syntax/stateDiagram.html)现在把 `stateDiagram-v2` 说成 `stateDiagram` 的兼容别名。在 Mermaid 11.14.0 里，同一张带 `direction`、嵌套状态和并发分区的图，用两个关键字画出来走的是同一个渲染器，尺寸也一样。有些工具内置的 Mermaid 很老，可能还把短写法当成另一种更简单的图，所以文中的示例都保留 `-v2`。

## 状态命名、别名和迁移条件怎么写

实际业务里的状态名很少只是一个英文单词，像“等待买家付款”“部分退款中”或者带括号的说明文字，直接裸写在 `-->` 两边很容易把解析器搞晕。稳妥的习惯是把展示文案收进双引号里配一个简短英文 id，比如 `state "等待付款" as awaiting_payment`，连线区域只管逻辑走向：

```markdown
state "等待付款" as awaiting_payment
state "已完成支付" as paid
awaiting_payment --> paid : 收到回调 [实付金额 == 订单总额]
```

Mermaid 也允许写 `id : 状态说明` 给节点挂一行描述，但在长图里这种写法跟连线冒号混在一起不好扫读，远不如顶部的 `state "..." as id` 一目了然。连线末尾冒号后面的文字会贴在箭头上，按 UML 状态图的习惯可以写“触发事件 + 方括号守卫条件”，比如 `重试 [次数 < 3]`；Mermaid 把冒号后面的整段内容当普通文本渲染，不去执行里面的表达式，方括号直接写进去不会触发语法冲突。

## 嵌套复合状态、分支判断与并发怎么画

当好几个子状态共享同一条外部逃生路径时，状态图比流程图省事的地方就体现出来了，比如支付校验和扣款途中用户随时可能点取消，如果画成流程图每个节点都要拉一根取消线出去，用复合状态只要在 `state 名字` 后面套一对花括号：

````markdown
```mermaid
stateDiagram-v2
    direction LR
    state "空闲" as Idle
    state "处理中" as Processing
    state "已完成" as Completed
    state "已取消" as Cancelled
    state "校验失败" as Failed

    [*] --> Idle
    Idle --> Processing : 发起订单

    state Processing {
        state "参数校验" as Validating
        state "扣款中" as Charging
        state CheckResult <<choice>>

        [*] --> Validating
        Validating --> CheckResult : 校验结果
        CheckResult --> Charging : 通过
        CheckResult --> Failed : 未通过
        Charging --> [*]
    }

    Processing --> Completed : 入账成功
    Processing --> Cancelled : 用户取消
    Failed --> Idle : 重新填写
    Completed --> [*]
    Cancelled --> [*]
```
````

花括号里面的 `[*]` 标明进入 `Processing` 大框后先落到哪个子状态，挂在 `Processing` 外框上的“用户取消”则代表无论里面正停在哪一步，都能走同一条迁移跳到“已取消”。上面的 `state CheckResult <<choice>>` 是 UML 里的伪状态标记，用双尖括号声明节点角色，常用的有三种：

| 标记写法 | 画出来的图形 | 适用场景 |
| --- | --- | --- |
| `<<choice>>` | 菱形判断点 | 一条进入迁移按条件走向互斥的几条分支 |
| `<<fork>>` | 粗黑横条或竖条 | 一条迁移同时拆出多条并行执行的子路径 |
| `<<join>>` | 粗黑横条或竖条 | 等待多条并行路径全部跑完后再汇合成下一步 |

Mermaid 11.14.0 里写 `[[choice]]`、`[[fork]]`、`[[join]]` 也能出同样的图形，不过双尖括号 `<<...>>` 符合通用 UML 习惯，对旧版渲染器兼容性更好。如果要表达上传资源和建立索引两件事并行跑完才算就绪，可以把 `<<fork>>` 和 `<<join>>` [成对写出来](https://mermaid.js.org/syntax/stateDiagram.html#forks)：

````markdown
```mermaid
stateDiagram-v2
    state split_work <<fork>>
    state merge_work <<join>>
    state "上传静态资源" as UploadAssets
    state "构建本地索引" as BuildIndex
    state "发布就绪" as Ready

    [*] --> split_work
    split_work --> UploadAssets
    split_work --> BuildIndex
    UploadAssets --> merge_work
    BuildIndex --> merge_work
    merge_work --> Ready : 全部完成
    Ready --> [*]
```
````

还有一类正交并发状态，比如播放器处于“运行中”时，画面播放暂停是一套状态，网络在线离线是另一套独立变化的状态，在复合状态内部单独写一行双横线 `--` 就能切出虚线分栏：

````markdown
```mermaid
stateDiagram-v2
    state "运行中" as Active
    [*] --> Active
    state Active {
        state "播放" as Playing
        state "暂停" as Paused
        [*] --> Playing
        Playing --> Paused : 空格键
        Paused --> Playing : 空格键
        --
        state "在线缓存" as Online
        state "离线播放" as Offline
        [*] --> Online
        Online --> Offline : 网络断开
        Offline --> Online : 重新连上
    }
    note right of Active
        播放状态与网络连接
        各自独立切换。
    end note
```
````

分栏线只能写[两个连字符](https://mermaid.js.org/syntax/stateDiagram.html#concurrency) `--`，每个分区各自维护自己的 `[*]` 起点。千万别手滑打成三个连字符 `---`，在 Markdown 里三根横线既是分割线又是演示模式分页符，放进 `stateDiagram-v2` 还会直接报词法错误。

## 调整方向、旁注框与自定义配色

状态图默认按从上往下（`TB`）排布，横向链路较长时单独加一行 `direction LR` 就能改成从左往右，也支持 `BT` 和 `RL`。复合状态的花括号内部同样可以单写 `direction`，只要没有连线从子状态直接跨出外框把内外层级绑死，内外就能各自按不同方向排。

需要给某个状态补背景说明时，用 `note right of 状态id` 或 `note left of 状态id` 挂旁注框。单行写法直接在后面跟冒号，比如 `note left of Idle : 等待外部请求进入`；多行写法不打冒号，换行写完正文后用 `end note` 收尾，就像上面播放器示例那样。配色上支持和流程图一致的 `classDef` 加 `:::类名`，比如 `classDef bad fill:#fde8e8,stroke:#c53030` 再写 `Failed:::bad`，平时如果经常在浅色和深色外观之间切换，尽量少写死高饱和底色，交给主题自动适配往往更耐看。

## 妙言与各平台底下怎么渲染

在 Mac、iPhone 和 iPad 版妙言里预览笔记时，Markdown 解析器先把代码块标记成 `language-mermaid`，随后预览层直接调用应用内置的 `mermaid.min.js`（Mermaid 11.14.0）在本地算出 SVG 替换原代码块，全程不发网络请求，写内部架构或交易状态机不会把源码传到外部服务器，断网时照常出图。渲染好的 SVG 会结合源码内容与浅色、深色外观缓存起来，切系统外观时自动重绘配色；如果要画的是客户端、网关和数据库之间按时间先后发请求的过程，换成 [Mermaid 时序图](/zh/blog/mermaid-sequence-diagram/) 会比硬塞进状态图清晰得多。

## 常见报错与排查办法

妙言遇到无法解析的 Mermaid 语法时会保留原始代码块，不在页面里塞一大块红色报错框免得污染 PDF 导出，所以预览里代码原样不动就是语法写岔了，十次有九次出在下面这几类写法上：

```text
%% 容易报错的写法示例：
Draft -->|提交| Review
Waiting for review --> Approved
Active : 进入动作: 启动计时器
---
```

先看连线标签是不是串成了流程图的竖线语法 `-->|提交|`，状态图里文字一律写在行尾冒号后面，改成 `Draft --> Review : 提交` 就能过。其次查未加引号的空格和多出来的冒号，裸写 `Waiting for review` 或在未加引号的描述里连打两个冒号都会截断词法分析，统一收进 `state "..." as id` 最省心。另外确认并发分隔线写的是 `--` 而不是 `---`，伪状态 `state x <<choice>>` 已经提前声明而不是直接拿没声明的名字当菱形连。

在 Mac 上写完想验证，可以输入 `/mermaid` 按 `Tab` 插入模板，贴入 `stateDiagram-v2` 代码后按 `⌘\` 开左右分栏或按 `⌘3` 看预览；图比较复杂想精准定位哪一行写错时，把代码粘进 [Mermaid 在线编辑器](/zh/tools/mermaid-editor/) 就能直接看到行号提示。妙言可在 [App Store](https://apps.apple.com/app/id6759252269) 下载，一次购买同时覆盖 Mac、iPhone 和 iPad，源码开放于 [GitHub](https://github.com/tw93/MiaoYan)。

## 常见问题

### `stateDiagram` 和 `stateDiagram-v2` 该写哪个？

现在的 Mermaid 里两个都行，用的是同一个渲染器。如果笔记还要拿到内置老版本 Mermaid 的工具里打开，就写 `stateDiagram-v2`。

### 为什么起点和终点都写 `[*]`，怎么区分？

这是沿用自 UML 与 PlantUML 的记法，`[*]` 出现在 `-->` 左边时画成实心初始圆点，出现在 `-->` 右边时画成双圈终止圆点，复合状态大框内部也可以放一对自己的 `[*]` 表示子流程起止。

### 状态图和流程图在实际写文档时怎么选？

围绕“同一个对象有哪些合法状态、什么事件触发切换”就画 `stateDiagram-v2`，比如工单状态、支付单流转、设备连接状态；围绕“一件事先做哪步、判断分支走哪边、跨几个服务怎么流转”就画 `flowchart`。

### 在 iPhone 和 iPad 上离线能看状态图并导出 PDF 吗？

可以，妙言在 Mac、iPhone 和 iPad 端都内置了 Mermaid 11.14.0，不需要联网就能渲染 `stateDiagram-v2`，导出 PDF、HTML 和长图时也会把渲染好的状态图一并带出去。
