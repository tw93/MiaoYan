#!/usr/bin/env python3
"""Runs edbench over every editor in turn, so slow drift on the machine lands
on all of them equally.

  bench.py size            opens each editor once and sets its window to 1200x800
  bench.py warm            one discarded launch per editor and file
  bench.py rounds 5        five interleaved rounds, one JSON line per launch

Beside this file: edbench (swiftc -O -o edbench edbench.swift), notes/ (python3
make-notes.py notes) and apps/<name>/<App>.app. Open every editor once by hand,
close its welcome screens, then copy profiles/ to saved/. It writes MiaoYan's
splitViewMode preference, so export that domain first if you use MiaoYan.
Run on 2026-12-25 with SKIP=zettlr:large.
"""
import json, os, pathlib, random, shutil, subprocess, sys, time
B = pathlib.Path(__file__).resolve().parent
A, P, N = B / "apps", B / "profiles", B / "notes"
def app(d): return str(next((A / d).glob("*.app")))
def lib(f):
    """A folder holding the one note, for editors that open folders."""
    d = B / "lib" / f; d.mkdir(parents=True, exist_ok=True)
    if not (d / f"{f}.md").exists(): shutil.copy(N / f"{f}.md", d)
    return d
def obsidian(f):
    prof = P / "obsidian"; prof.mkdir(parents=True, exist_ok=True)
    v = lib(f); o = v / ".obsidian"; o.mkdir(exist_ok=True)
    (prof / "obsidian.json").write_text(json.dumps({"vaults": {"0123456789abcdef": {"path": str(v), "ts": 1766600000000, "open": True}}, "updateDisabled": True}))
    leaf = {"id": "c1", "type": "leaf", "state": {"type": "markdown", "state": {"file": f"{f}.md", "mode": "source", "source": False}}}
    (o / "workspace.json").write_text(json.dumps({"main": {"id": "a1", "type": "split", "children": [{"id": "b1", "type": "tabs", "children": [leaf]}], "direction": "vertical"}, "active": "c1", "lastOpenFiles": [f"{f}.md"]}))
    return [], ["--user-data-dir=" + str(prof)]
def fresh(d):
    """Puts back the profile saved after setup, so no launch inherits the tabs of the last one."""
    s, p = B / "saved" / d, P / d
    if s.exists(): shutil.rmtree(p, ignore_errors=True); shutil.copytree(s, p, symlinks=True)
def electron(d):
    return lambda f: fresh(d) or (["--file", str(lib(f) / f"{f}.md")], ["--user-data-dir=" + str(P / d)])
def plain(*extra): return lambda f: (["--file", str(lib(f) / f"{f}.md")], list(extra))
def miaoyan(f):
    subprocess.run(["defaults", "write", "com.tw93.miaoyan", "splitViewMode", "-bool", "NO"])
    return ["--file", str(lib(f) / f"{f}.md")], ["-storageUrl", str(lib(f)), "-SUEnableAutomaticChecks", "NO"]
E = {"miaoyan": ("miaoyan", miaoyan), "macdown3000": ("macdown3000", plain("-SUEnableAutomaticChecks", "NO")),
     "typora": ("typora", plain()), "marktext": ("marktext", electron("marktext")), "zettlr": ("zettlr", electron("zettlr")), "obsidian": ("obsidian", obsidian)}
def one(name, f, label, log):
    d, make = E[name]; opts, passed = make(f)
    cmd = [str(B / "edbench"), "run", "--app", app(d), *opts, "--label", label, "--out", str(B / "shots"), "--rest", "6", "--limit", "90"] + (["--", *passed] if passed else [])
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode == 0:
        row = json.loads(r.stdout.strip().split("\n")[-1]); row.update(editor=name, note=f)
        row["file"] = f"{f}.md"
        with open(log, "a") as h: h.write(json.dumps(row, ensure_ascii=False) + "\n")
        print(label, *(f"{k}={row[k]}" for k in ("window_ms", "ready_ms", "quiet_ms", "memory_mb", "settled", "host_busy_before", "window")), flush=True)
    else: print(label, "FAILED", r.returncode, flush=True)
    if r.stderr.strip(): print("  ", r.stderr.strip()[:300], flush=True)
verb = sys.argv[1]; only = os.environ.get("ONLY", "").split(",") if os.environ.get("ONLY") else list(E)
notes = os.environ.get("NOTES", "note,large").split(",")
if verb == "size":
    for n in only:
        d, make = E[n]; opts, passed = make("note"); a = app(d)
        f = [opts[1]] if opts else []
        subprocess.run(["open", "-a", a, *f, *(["--args", *passed] if passed else [])]); time.sleep(9)
        r = subprocess.run([str(B / "edbench"), "place", "--app", a, "--rect", "200,120,1200,800"], capture_output=True, text=True)
        time.sleep(1.5); print(n, r.stdout.strip(), r.stderr.strip(), flush=True)
        subprocess.run(["osascript", "-e", f'tell application "{a}" to quit'], timeout=30); time.sleep(3)
elif verb == "warm":
    for n in only:
        for f in notes: one(n, f, f"warm-{n}-{f}", B / "warm.jsonl")
else:
    rnd = random.Random(20261225)
    for i in range(int(os.environ.get("FROM", 1)), int(sys.argv[2]) + 1):
        for f in notes:
            order = [n for n in only if f"{n}:{f}" not in os.environ.get("SKIP", "").split(",")]; rnd.shuffle(order)
            for n in order: one(n, f, f"r{i}-{n}-{f}", B / "raw.jsonl")
