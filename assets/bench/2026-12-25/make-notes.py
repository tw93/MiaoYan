#!/usr/bin/env python3
"""Write the two notes the editors open: note.md (about 10 KB) and large.md
(about 2 MB). The text is generated from a fixed seed, so every run writes the
same bytes. Both hold headings, prose, lists, tables, quotes and fenced code,
and no math, diagrams or images, which not every editor draws."""
import hashlib
import pathlib
import random
import sys

WORDS = ("paper river window letter garden morning signal archive bridge copper lantern method harbor engine "
         "winter table margin column pocket number figure kitchen market corner season journal village mirror "
         "carries opens settles follows records measures keeps turns gathers answers reaches moves holds waits "
         "slowly quietly early often nearly almost twice again between under across beyond around before after "
         "small plain steady narrow bright careful open common early quiet long the a its this that every").split()


def sentence(r):
    s = " ".join(r.choice(WORDS) for _ in range(r.randint(8, 18)))
    if r.random() < 0.25:
        w = s.split(" ")
        i = r.randrange(len(w))
        w[i] = r.choice(("**%s**", "*%s*", "`%s`", "[%s](https://example.com/)")) % w[i]
        s = " ".join(w)
    return s[0].upper() + s[1:] + "."


def section(r, n):
    out = [f"## Section {n}: {r.choice(WORDS)} {r.choice(WORDS)}", ""]
    for _ in range(3):
        out += [" ".join(sentence(r) for _ in range(r.randint(3, 6))), ""]
    out += [f"- {sentence(r)}" for _ in range(4)] + [""]
    out += [f"- [{r.choice(' x')}] {sentence(r)}" for _ in range(2)] + [""]
    if n % 2 == 0:
        out += ["| Item | Count | Note |", "| --- | ---: | --- |"]
        out += [f"| {r.choice(WORDS)} | {r.randint(1, 999)} | {r.choice(WORDS)} {r.choice(WORDS)} |" for _ in range(5)] + [""]
    if n % 3 == 0:
        out += ["```python", f"def step_{n}(rows):", "    total = 0", "    for row in rows:", "        total += row.count", "    return total", "```", ""]
    if n % 5 == 0:
        out += [f"> {sentence(r)}", ""]
    return "\n".join(out)


def write(path, size):
    r = random.Random(20261225)
    parts, length, n = [f"# {path.stem.title()} note for the editor benchmark\n"], 0, 0
    while length < size:
        n += 1
        s = section(r, n)
        parts.append(s)
        length += len(s) + 1
    text = "\n".join(parts).rstrip("\n") + "\n"
    path.write_text(text, encoding="utf-8")
    print(path.name, len(text.encode()), "bytes", text.count("\n"), "lines", hashlib.sha256(text.encode()).hexdigest())


out = pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
write(out / "note.md", 10_000)
write(out / "large.md", 2_000_000)
