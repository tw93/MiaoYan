To draw a state machine in Markdown, put `stateDiagram-v2` on the first line of a `mermaid` fenced code block, connect states with `-->`, and mark the start and end points with `[*]`. The shorter `stateDiagram` draws the same picture in current Mermaid, and `stateDiagram-v2` is the safer spelling for older renderers. State diagrams fit lifecycles where one object moves between named modes on specific events, whereas step-by-step procedures belong in a [Mermaid flowchart](/blog/mermaid-flowchart/). Every diagram below opens in the [Mermaid live editor](/tools/mermaid-editor/), and the other diagram types are summarized in [Mermaid in Markdown](/blog/mermaid-diagrams-in-markdown/).

## The smallest state diagram and what `v2` means

````markdown
```mermaid
stateDiagram-v2
    [*] --> Draft
    Draft --> Review : submit
    Review --> Draft : request changes
    Review --> Published : approve
    Published --> [*]
```
````

Each line declares a transition between two state identifiers. A single-word state comes into existence on first use without prior declaration. The `[*]` token draws both the solid initial circle and the ringed final circle; Mermaid picks the symbol from whether `[*]` sits on the left or right of `-->`.

You will meet both spellings when copying snippets. [The Mermaid documentation](https://mermaid.js.org/syntax/stateDiagram.html) now calls `stateDiagram-v2` a backwards-compatible alias for `stateDiagram`. In Mermaid 11.14.0, a test diagram with `direction`, a composite state and concurrent regions comes out at the same size from the same renderer under either keyword. Tools that bundle a much older Mermaid may still treat the short form as a separate, simpler diagram, so the examples here keep `-v2`.

## Naming states, aliases, and transition guards

Bare identifiers work for single words like `Idle` or `Closed`. Once a state name contains spaces, punctuation, or non-ASCII text, declare it with `state "Label" as id` and reference the short `id` in transitions:

```markdown
state "Waiting for payment" as awaiting_payment
state "Paid in full" as paid
awaiting_payment --> paid : webhook [amount == total]
```

Mermaid also accepts `id : Label` to describe a state, though `state "Label" as id` is easier to scan because it never looks like an arrow label. Text after a colon on a `-->` line sits on the arrow itself. In UML statecharts, that label conventionally combines an event trigger with an optional guard condition in square brackets, such as `retry [attempts < 3]`. Mermaid treats everything after `:` as plain text, so square brackets need no escaping.

## Composite states, choices, forks, and concurrent regions

A lifecycle earns a state diagram over a flowchart once several sub-states share one outer transition, such as cancelling an order from any step inside payment processing. Wrap sub-states in curly braces after `state Name`:

````markdown
```mermaid
stateDiagram-v2
    direction LR
    [*] --> Idle
    Idle --> Processing : start

    state Processing {
        [*] --> Validating
        Validating --> CheckResult : check
        state CheckResult <<choice>>
        CheckResult --> Charging : valid
        CheckResult --> Failed : invalid
        Charging --> [*]
    }

    Processing --> Completed : settled
    Processing --> Cancelled : cancel
    Failed --> Idle : edit
    Completed --> [*]
    Cancelled --> [*]
```
````

Inside `Processing`, the inner `[*]` marks which sub-state runs first, and transitions attached to `Processing` apply to the entire group rather than repeating `cancel` arrows from every inner node.

Stereotypes in double angle brackets turn a state identifier into a UML pseudo-state:

| Stereotype | Drawn as | When to use it |
| --- | --- | --- |
| `<<choice>>` | Diamond | One incoming transition branches into mutually exclusive paths by condition |
| `<<fork>>` | Thick bar | One incoming transition splits into parallel states that run simultaneously |
| `<<join>>` | Thick bar | Parallel states finish before a single outgoing transition continues |

Mermaid 11.14.0 also accepts `[[choice]]`, `[[fork]]`, and `[[join]]`, though `<<...>>` matches standard UML notation. Here is how `<<fork>>` and `<<join>>` [pair up](https://mermaid.js.org/syntax/stateDiagram.html#forks) when two background tasks must both finish:

````markdown
```mermaid
stateDiagram-v2
    state split_work <<fork>>
    state merge_work <<join>>

    [*] --> split_work
    split_work --> UploadAssets
    split_work --> BuildIndex
    UploadAssets --> merge_work
    BuildIndex --> merge_work
    merge_work --> Ready : all tasks done
    Ready --> [*]
```
````

When two independent state machines run side by side inside one active mode, such as playback status alongside network connectivity, separate them inside a composite state with `--` on its own line:

````markdown
```mermaid
stateDiagram-v2
    [*] --> Active
    state Active {
        [*] --> Playing
        Playing --> Paused : toggle
        Paused --> Playing : toggle
        --
        [*] --> Online
        Online --> Offline : connection lost
        Offline --> Online : reconnected
    }
    note right of Active
        Playback and connectivity
        change independently.
    end note
```
````

Write exactly [two hyphens](https://mermaid.js.org/syntax/stateDiagram.html#concurrency) (`--`), never three (`---`). Three hyphens act as Markdown's horizontal rule and slide separator, and Mermaid's state lexer rejects them.

## Direction, notes, and styling

State diagrams flow top to bottom (`TB`) by default. Adding `direction LR` switches the layout to left-to-right, and `BT` or `RL` reverse those axes. You can also place `direction` inside a composite state to orient its sub-states independently when arrows do not cross the group boundary.

Attach callouts with `note right of StateId` or `note left of StateId`. A one-line note uses a colon (`note left of Idle : Waiting for input`), while a multi-line note omits the colon and closes with `end note`. For restrained emphasis, `classDef errorState fill:#fde8e8,stroke:#c53030` and `Failed:::errorState` highlight exception states; keep custom fills subtle so both light and dark modes stay readable.

## How rendering works in MiaoYan

In MiaoYan on Mac, iPhone, and iPad, the Markdown parser emits a `<code class="language-mermaid">` block, and the preview hands its text to the bundled `mermaid.min.js` (Mermaid 11.14.0). Rendering runs locally inside the WebView with zero network requests, keeping internal architecture private and working offline. Rendered SVGs are cached per diagram and appearance theme. When modeling request-response messages across multiple services rather than one entity's modes, a [Mermaid sequence diagram](/blog/mermaid-sequence-diagram/) is usually clearer.

## Common syntax traps and how to check

MiaoYan leaves unparseable Mermaid blocks as raw code rather than injecting error banners that would leak into PDF exports. Check these five traps first:

```text
%% Broken examples to avoid:
Draft -->|submit| Review
state Waiting for review
Active : Entry: start timer
---
```

1. **Flowchart pipe labels (`-->|submit|`).** Pipes belong to `flowchart`. Use a trailing colon instead: `Draft --> Review : submit`.
2. **Unquoted spaces in state IDs.** Alias multi-word names first: `state "Waiting for review" as waiting`.
3. **Extra colons in unquoted text.** Stray colons split tokens early; quote labels inside `state "..." as id`.
4. **Three hyphens (`---`) instead of `--`.** Concurrent regions require `--`.
5. **Undeclared `<<choice>>` nodes.** Declare `state checkName <<choice>>` so Mermaid draws a diamond instead of a named box.

On Mac, type `/mermaid` and press `Tab` to insert a starter fence, then press `⌘\` for split view or `⌘3` for preview. Paste tricky blocks into the [Mermaid live editor](/tools/mermaid-editor/) to read exact parser line numbers. MiaoYan is on the [App Store](https://apps.apple.com/app/id6759252269) for Mac, iPhone, and iPad, with source code on [GitHub](https://github.com/tw93/MiaoYan).

## FAQ

### Should I ever use `stateDiagram` instead of `stateDiagram-v2`?

Either works in current Mermaid, where the two keywords share one renderer. Keep `stateDiagram-v2` if the note may also be opened in a tool that bundles an older Mermaid.

### Why does `[*]` mark both the start and the end?

Mermaid follows PlantUML notation: `[*]` on the left of `-->` draws the solid initial dot, and `[*]` on the right draws the ringed terminal dot. Each composite state can include its own inner `[*]` pair.

### When should I pick `stateDiagram-v2` over `flowchart`?

Use `stateDiagram-v2` for the lifecycle of one object, such as an order, connection, or background job, where valid states and transitions matter. Use `flowchart` for procedures and multi-service pipelines.

### Do state diagrams work offline on iPhone and iPad?

Yes. MiaoYan bundles Mermaid 11.14.0 across Mac, iPhone, and iPad, rendering `stateDiagram-v2` offline in previews as well as PDF, HTML, and image exports.
