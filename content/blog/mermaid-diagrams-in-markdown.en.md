To draw a diagram in Markdown, put its text description inside a fenced code block tagged `mermaid`, and a Mermaid-aware preview renders it as an SVG image. The same approach works for PlantUML and Markmap, each with its own language tag. Mermaid and Markmap run from JavaScript bundled in MiaoYan, so they work offline. PlantUML does not: MiaoYan sends the diagram text to the public plantuml.com server, which matters if the diagram is private. Every Mermaid example below opens in the [Mermaid live editor](/tools/mermaid-editor/), where you can change it and download the diagram as SVG or PNG.

## Flowcharts

````markdown
```mermaid
flowchart LR
    Draft --> Review{Approved?}
    Review -->|yes| Publish
    Review -->|no| Draft
```
````

The first line sets the diagram type and direction. `TD` or `TB` runs top to bottom, `LR` left to right, and `BT` and `RL` reverse those. `graph` works as a synonym for `flowchart`. A bare word is a node with a box shape. `Review{Approved?}` makes a diamond, and other shapes such as rounded boxes, circles and cylinders have their own bracket forms listed in the Mermaid flowchart documentation. `-->|yes|` puts a label on the line.

Group nodes with a `subgraph` block that closes with `end`:

````markdown
```mermaid
flowchart TD
    subgraph Editor
        A[Write] --> B[Preview]
    end
    B --> C[Export]
```
````

[The Mermaid documentation](https://mermaid.js.org/syntax/flowchart.html#a-node-with-text) warns that a node whose text is the lowercase word `end` breaks the chart. Write `End` or `END` instead. Node shapes, edge styles and subgraph direction are in [Mermaid flowchart syntax](/blog/mermaid-flowchart/).

## Sequence diagrams

````markdown
```mermaid
sequenceDiagram
    participant A as Alice
    participant B as Bob
    A->>B: Hello Bob
    Note right of A: Alice starts the chat
    B-->>A: Hi Alice
```
````

`->>` is a solid line with an arrowhead and `-->>` is a dotted one, which is the usual way to show a reply. `participant X as Name` gives a short id a readable label. Notes are placed with `Note right of`, `left of` or `over`, as in the Mermaid sequence-diagram documentation. Activation bars, `alt` and `loop` blocks and a full login example are in [Mermaid sequence diagrams](/blog/mermaid-sequence-diagram/).

## Gantt charts

````markdown
```mermaid
gantt
    dateFormat YYYY-MM-DD
    section Build
    Design  :a1, 2026-11-02, 3d
    Develop :after a1, 5d
```
````

`dateFormat` specifies how dates in task lines are formatted, and the Mermaid documentation gives `YYYY-MM-DD` as the default. Each `section` groups tasks. A task line is a title, a colon, then metadata such as an id, a start date or `after <id>`, and a duration. Dates in the example are illustrative. Task syntax and excluding weekends are in [Mermaid gantt charts](/blog/mermaid-gantt-chart/).

## Timelines

````markdown
```mermaid
timeline
    title Writing a book
    section Draft
        January : Outline
        February : First chapters : Research trip
    section Revise
        March : Second draft
        April : Copy edit
```
````

Each line is a time period, a colon and an event. More events for the same period take more colons, or go on the next lines starting with a colon. Periods are plain text rather than dates, so `Q1`, `Week 3` or `Draft` work as well as years. `section` groups periods so they share one colour, and `title` sits above the chart. Periods run left to right in the order you write them; `timeline TD` stacks them top to bottom instead, which reads better on a phone or with a long list. `TD` arrived in Mermaid 11.14.0, the version MiaoYan bundles, and older Mermaid versions do not accept it. Reach for a timeline when only the order of events matters, and for the Gantt chart above when dates and durations do. The full syntax and more examples are in [Mermaid timeline in Markdown](/blog/mermaid-timeline/).

## A Mermaid timeline example

Use `timeline` to put milestones in order. The text before the colon is the date or phase, and the text after it is the event. Use a Gantt chart when you also need to show when tasks start and finish.

````markdown
```mermaid
timeline
  Jan : First draft
  Feb : Review : Revisions
  Mar : Publish
```
````

## Class and ER diagrams

When the subject is code rather than a process, start the block with `classDiagram` and join classes with arrows such as `<|--` for inheritance; members, visibility marks and generics are in [Mermaid class diagram syntax](/blog/mermaid-class-diagram/). For database tables use `erDiagram`, where the ends of each line say how many rows can match, covered in [Mermaid ER diagrams](/blog/mermaid-er-diagram/).

## PlantUML and Markmap as alternatives

Mermaid covers flowcharts, sequence diagrams, Gantt charts, class diagrams and more, with concise syntax. PlantUML has a longer history with UML, and its syntax is more verbose. Choose it when you already have PlantUML sources or need a UML construct Mermaid draws poorly.

````markdown
```plantuml
@startuml
participant A
participant B
A -> B: message
@enduml
```
````

Markmap is different. It turns an ordinary Markdown outline into an interactive mind map, using the heading and list hierarchy as branches.

````markdown
```markmap
# Release plan
- Design
  - Wireframes
- Build
  - Editor
  - Preview
```
````

Use Markmap to brainstorm a tree structure, and paste the outline into the [Markmap editor](/tools/markmap-editor/) when you want to fold branches or save the map as PNG or SVG. Use Mermaid when relationships between boxes matter, such as who calls whom or what follows what.

In MiaoYan you do not have to remember the fences. Type `/mermaid`, `/plantuml` or `/markmap` and press `Tab` to insert a template, or open the Format menu and choose Quick Input.

On iPhone or iPad, type `/mermaid` and tap the suggestion above the keyboard, or press Tab on a hardware keyboard. Open the note in the reader to see the diagram.

## How it actually works

A fenced block with a language tag is just text to the Markdown parser, which emits an HTML code element with a `language-mermaid` class. After the page loads, a script in the preview looks for those classes. For Mermaid it calls the bundled library to turn the text into SVG and replaces the code block. For Markmap it renders into the same spot using the bundled Markmap and d3 files. For PlantUML it encodes the text into a URL and sets that as an image source pointing to `https://www.plantuml.com/plantuml/svg/`, so the image comes from that server.

That last step affects privacy. Because the text travels in the URL, anything in the diagram, such as internal service names, leaves your Mac when the preview renders. PlantUML documentation says you can run your own server, but MiaoYan hardcodes the public address into the preview script, with no setting to change it. For private architecture diagrams, use Mermaid.

The preview also adapts the diagram colors to light or dark appearance, and it caches rendered Mermaid SVG by diagram text.

## What goes wrong and how to check

- **The diagram stays as code.** For Mermaid, a syntax error is the usual cause. MiaoYan keeps the original fenced source in place when rendering fails and does not inject an error message into the page, so an unrendered code block is the indicator. Paste the source into the Mermaid live editor or compare it with the documentation.
- **A flowchart breaks on one node.** Check for the lowercase word `end`, unbalanced brackets, or special characters inside a label. Quote the label if needed, for example `A["Cost (USD)"]`.
- **PlantUML shows "Failed to load diagram" and then the code.** The server was unreachable or you are offline. MiaoYan falls back to the source text.
- **Markmap looks empty.** The block needs at least a heading or a list. The root is usually the first `# ` heading.
- **A big diagram is unreadable.** Split it. Two small diagrams explain more than one with forty nodes.

A quick test is to insert `/mermaid` plus `Tab`, switch to preview with `⌘3` or split mode with `⌘\`, and confirm that three connected boxes appear. Then disconnect Wi-Fi, reload, and confirm Mermaid still renders while PlantUML does not.

## Limits

Mermaid's rendering depends on the version bundled in the app, Mermaid 11.14.0 in MiaoYan V4.18.0, so a diagram type added after it is missing. Check a new type with a small example before building on it. PlantUML needs a network connection. Exports to HTML, PDF and image come from the preview, so verify an exported file once if diagrams matter; [Markdown to PDF on Mac](/blog/markdown-to-pdf-mac/) covers page breaks in a PDF. For deck use, all three diagram types are initialized in presentation mode, covered in [Markdown to slides](/blog/markdown-to-slides/).

Related reading: the [Markdown cheat sheet](/blog/markdown-cheat-sheet/) for the fence syntax and [LaTeX math in Markdown](/blog/latex-math-in-markdown/) for formulas. MiaoYan is on the [App Store](https://apps.apple.com/app/id6759252269), and its source is at [github.com/tw93/MiaoYan](https://github.com/tw93/MiaoYan).

## FAQ

### Can I draw a diagram without a network connection?

Yes, with Mermaid or Markmap in MiaoYan. PlantUML needs the public server.

### Which should I learn first?

Mermaid. It has the broadest coverage with the shortest syntax, and many Markdown tools render it, including VS Code's built-in preview.

### Do other editors render the same fences?

Often. [Typora lists](https://support.typora.io/Draw-Diagrams-With-Markdown/) Mermaid, flowchart.js and sequence diagrams, and [VS Code's built-in preview](https://code.visualstudio.com/docs/languages/markdown#_mermaid-diagram-rendering) renders `mermaid` blocks. PlantUML and Markmap support varies, so check before moving a note.
