To see what changed between two Markdown drafts, open [Markdown diff](/tools/markdown-diff/). Paste the old draft into Original text and the new draft into Revised text. The page marks added and removed lines and shows what changed within a line. It compares and keeps the drafts in this browser, so you can pick up where you left off after a reload.

The sample checklist is already filled in, so the first paint is a real diff, not an empty form. Replace both sides with your own drafts when you are ready.

## What one pass compares

The page splits each field on line breaks, then aligns the lines. It first skips the shared opening and the shared ending, and it aligns only the middle that actually differs. That alignment is a longest common subsequence. Unchanged lines stay plain. A run of removed lines followed by a run of added lines is paired in order: the first removed line with the first added line, then the next, and so on. A leftover line on only one side is a pure deletion or a pure addition.

A paired line also shows what changed within it. Change 清理 to 清空 and the old draft highlights 理 while the new one highlights 空. Change `screenshots` to `screenshots for Mac and iPhone` and the added words light up. Each Han character, kana character, and Hangul syllable is compared separately. A run of letters, digits, or underscores is compared as a group.

The line under the result reads `+N added, −N removed, M unchanged`. When the two fields match, it reads `Both texts are identical.` The result region says `Paste text in both panes to compare.` only when there is nothing to draw, which is the state after you clear both fields.

## Read the diff, then copy the changes

1. Open [Markdown diff](/tools/markdown-diff/).
2. Put the older draft in Original text and the newer draft in Revised text. Paste over the sample, or select it and replace it.
3. Read the count. The default is a split table: the old line on the left, the new line on the right, each with its line number.
4. Press Unified view for one column. A removed line is prefixed with a minus, an added line with a plus. Press the same control again to return to the split. The control's pressed state is what the page stores; the label stays Unified view.
5. Press Ignore whitespace to look past indentation or extra spaces on the same line. The tool collapses whitespace within each line and trims the ends before comparing, while displaying the original text. Splitting a line into two still counts as a change.
6. Press Copy diff. The clipboard receives the changes in unified diff style. The first two lines are `--- original.md` and `+++ revised.md`. Each following line starts with a space, a minus, or a plus. The status line reads `Unified diff copied.` Swap sides exchanges the two fields and reads `Swapped left and right panes.` Clear empties both fields, reads `Cleared.`, and shows Undo until you type again.

Copy diff writes the same text whichever view is on screen. You do not have to switch to Unified view first.

## Quick reference for every control

| Control | What it does | Changes the text? |
| --- | --- | --- |
| Unified view | Toggles between two columns and one stacked column | No |
| Ignore whitespace | Collapses inline spaces and trims line ends during comparison | No (original text stays displayed) |
| Swap sides | Exchanges Original text and Revised text | Yes, flips the two panes |
| Clear / Undo | Empties both panes; Undo restores them until you type again | Yes |
| Copy diff | Copies standard `--- original.md` / `+++ revised.md` unified diff | No |

## What this pass will not do

The tool does not parse Markdown. A renamed heading is a changed line, not a moved section. A table that gained a column is a run of changed lines. Code fences are lines of text, same as prose.

If the two line counts in the changed section multiply to more than 2,500,000, the tool skips line alignment. It counts that section’s old lines as removed and its new lines as added. The display can still pair those lines by order and highlight words inside them. If the token counts for a single pair multiply to more than 40,000, the tool highlights the whole line. For a closer look at a long draft, compare it one section at a time.

Ignore whitespace hides a spacing edit you meant to keep, including a change that only inserts a blank line's worth of spaces, once the trimmed lines compare equal. Turn it off before you copy, if the spaces themselves are the edit.

Copy diff needs the browser's clipboard permission. If the browser refuses, the status line reads `This browser did not allow copying.` The diff is still on the page.

The last pair is stored in this browser under the key `miaoyan.markdown-diff.draft`, as the two field values. A reload restores them and replaces the sample. If the browser refuses to store the draft, the page drops that saved copy and keeps comparing what is on screen. Clearing this browser's data for the site drops the draft too. The comparison itself is not posted. If analytics on the page is allowed, copying records that the diff tool copied a diff. It does not record the text.

This page is for two drafts you still have in front of you. A note that already keeps its own snapshots is a different job: [Markdown note version history](/blog/markdown-note-version-history/) is the in-app list, up to 20 snapshots on that Mac. A folder of files that should still differ after you close the tab belongs in [Git for Markdown notes](/blog/git-for-markdown-notes/).

## FAQ

### Does the page upload the two drafts?

No. The diff is computed in the page. The drafts stay in the two fields, and the last pair is saved in this browser's storage.

### Why does a Chinese edit highlight one character, while an English edit highlights a word?

The inner comparison treats one Han character, one kana character, or one Hangul syllable as a token, and treats a run of letters or digits as a single token.

### The two sides look the same after Ignore whitespace. Did the text change?

Spaces may still differ. Ignore whitespace treats a line as unchanged after collapsing whitespace. Turn it off to see the spaces.

### Do I have to switch to Unified view before copying?

No. Copy diff always copies the diff as text, with `--- original.md` and `+++ revised.md`, whichever view is showing.
