## How it compares

Paste the original Markdown on the left and the revised version on the right to see every added, removed and edited line highlighted below. Modified lines highlight exact changed words and CJK characters inline, so spotting small phrasing tweaks in an article or an AI-edited draft takes seconds.

Switch between Split view and Unified view, ignore whitespace changes when reformatting indentation, swap the two panes, or copy a standard unified diff patch for GitHub issues, pull requests and code reviews.

## Common workflows

- **Review AI-edited drafts.** Paste your original note on the left and the model's rewrite on the right to verify no facts, links or code samples shifted silently.
- **Check copy edits before publishing.** Turn on Ignore whitespace when one editor reflowed spaces or indentation so only real word changes stand out.
- **Share a compact patch.** Copy diff always emits `--- original.md` and `+++ revised.md` unified syntax regardless of whether Split or Unified view is active.
- **Undo an accidental clear.** After pressing Clear, an Undo button restores both panes until you type again.

## Limits and alternatives

The tool compares plain lines without parsing Markdown structure. For very large diffs, line alignment skips sections where old line count times new line count exceeds 2,500,000, and inline token diffing falls back to whole-line highlighting when a pair exceeds 40,000 token combinations.

| Need | Best option |
| --- | --- |
| Two drafts you already have on screen | This browser diff tool |
| Past snapshots of one note inside MiaoYan | In-app [version history](/blog/markdown-note-version-history/) (up to 20 snapshots on Mac) |
| Multi-file history across weeks or teams | [Git for Markdown notes](/blog/git-for-markdown-notes/) |

For a full walkthrough of edge cases, see [Compare two Markdown drafts in the browser](/blog/compare-two-markdown-drafts/).

## FAQ

### How does it handle Chinese and English mixed edits?

Inline highlights tokenize Chinese, Japanese and Korean characters individually while keeping English words together, so editing one Chinese character in a sentence marks only that character rather than the entire paragraph.

### Can I compare plain text as well as Markdown?

Yes. Any plain text, prose draft, config snippet or Markdown document works in both panes.

### Is the diff sent to a server?

No. All diffing runs locally inside your browser and your last comparison stays in browser storage.
