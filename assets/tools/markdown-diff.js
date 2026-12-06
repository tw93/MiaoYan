// Markdown Diff on /tools/markdown-diff/ (scripts/build-tools.py).
// Line-level LCS diff with intra-line word highlights for modified lines,
// split or unified view, and standard unified diff export. Nothing leaves the browser.
(function () {
  "use strict";
  var data = JSON.parse(document.getElementById("diff-data").textContent);
  var S = data.strings;
  var tool = document.getElementById("diff-tool");
  var leftEl = document.getElementById("diff-left");
  var rightEl = document.getElementById("diff-right");
  var outEl = document.getElementById("diff-output");
  var statusEl = document.getElementById("diff-status");
  var countEl = document.getElementById("diff-count");
  var undoBtn = document.getElementById("diff-undo");
  var modeBtn = document.getElementById("diff-mode");
  var wsBtn = document.getElementById("diff-ws");

  var DRAFT_KEY = "miaoyan.markdown-diff.draft";
  var edited = false;
  var lastCleared = null;
  var lastOps = [];

  function track(name, params) {
    if (typeof window.gtag === "function") window.gtag("event", name, params || {});
  }
  function say(text) { statusEl.textContent = text || ""; }
  function fill(tpl, vals) {
    return tpl.replace(/\{(\w+)\}/g, function (_, k) { return vals[k]; });
  }
  function esc(s) {
    return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function norm(line, ignoreWs) {
    return ignoreWs ? line.replace(/\s+/g, " ").trim() : line;
  }

  // LCS diff on arrays with common prefix/suffix trimming.
  function diffSeq(a, b, eq) {
    var start = 0;
    var aEnd = a.length;
    var bEnd = b.length;
    while (start < aEnd && start < bEnd && eq(a[start], b[start])) start++;
    while (aEnd > start && bEnd > start && eq(a[aEnd - 1], b[bEnd - 1])) { aEnd--; bEnd--; }

    var ops = [];
    for (var p = 0; p < start; p++) ops.push({ type: "eq", a: a[p], b: b[p], ai: p + 1, bi: p + 1 });

    var n = aEnd - start;
    var m = bEnd - start;
    if (n * m > 2500000) {
      // Fallback for extreme inputs to avoid blocking the main thread.
      for (var i0 = 0; i0 < n; i0++) ops.push({ type: "del", a: a[start + i0], ai: start + i0 + 1 });
      for (var j0 = 0; j0 < m; j0++) ops.push({ type: "add", b: b[start + j0], bi: start + j0 + 1 });
    } else if (n > 0 || m > 0) {
      var dp = new Int32Array((n + 1) * (m + 1));
      var stride = m + 1;
      for (var i = n - 1; i >= 0; i--) {
        for (var j = m - 1; j >= 0; j--) {
          if (eq(a[start + i], b[start + j])) {
            dp[i * stride + j] = dp[(i + 1) * stride + (j + 1)] + 1;
          } else {
            var down = dp[(i + 1) * stride + j];
            var right = dp[i * stride + (j + 1)];
            dp[i * stride + j] = down >= right ? down : right;
          }
        }
      }
      var x = 0, y = 0;
      while (x < n && y < m) {
        if (eq(a[start + x], b[start + y])) {
          ops.push({ type: "eq", a: a[start + x], b: b[start + y], ai: start + x + 1, bi: start + y + 1 });
          x++; y++;
        } else if (dp[(x + 1) * stride + y] >= dp[x * stride + (y + 1)]) {
          ops.push({ type: "del", a: a[start + x], ai: start + x + 1 });
          x++;
        } else {
          ops.push({ type: "add", b: b[start + y], bi: start + y + 1 });
          y++;
        }
      }
      while (x < n) { ops.push({ type: "del", a: a[start + x], ai: start + x + 1 }); x++; }
      while (y < m) { ops.push({ type: "add", b: b[start + y], bi: start + y + 1 }); y++; }
    }

    for (var s = 0; s < a.length - aEnd; s++) {
      ops.push({ type: "eq", a: a[aEnd + s], b: b[bEnd + s], ai: aEnd + s + 1, bi: bEnd + s + 1 });
    }
    return ops;
  }

  function tokenizeInline(line) {
    // Split into CJK chars, Latin/digit runs, spaces, or single punctuation.
    return line.match(/[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF]|[A-Za-z0-9_]+|\s+|./g) || [];
  }

  function inlinePair(oldLine, newLine) {
    var a = tokenizeInline(oldLine);
    var b = tokenizeInline(newLine);
    if (a.length * b.length > 40000) return { del: esc(oldLine), add: esc(newLine) };
    var ops = diffSeq(a, b, function (x, y) { return x === y; });
    var delHtml = "";
    var addHtml = "";
    ops.forEach(function (op) {
      if (op.type === "eq") {
        var t = esc(op.a);
        delHtml += t;
        addHtml += t;
      } else if (op.type === "del") {
        delHtml += '<span class="diff-w-del">' + esc(op.a) + "</span>";
      } else {
        addHtml += '<span class="diff-w-add">' + esc(op.b) + "</span>";
      }
    });
    return { del: delHtml, add: addHtml };
  }

  // Pair consecutive del + add blocks into split rows with intra-line word marks.
  function buildRows(ops) {
    var rows = [];
    var i = 0;
    while (i < ops.length) {
      if (ops[i].type === "eq") {
        rows.push({ kind: "eq", ai: ops[i].ai, bi: ops[i].bi, aHtml: esc(ops[i].a), bHtml: esc(ops[i].b) });
        i++;
        continue;
      }
      var dels = [];
      var adds = [];
      while (i < ops.length && ops[i].type !== "eq") {
        if (ops[i].type === "del") dels.push(ops[i]);
        else adds.push(ops[i]);
        i++;
      }
      var max = Math.max(dels.length, adds.length);
      for (var k = 0; k < max; k++) {
        var d = dels[k] || null;
        var a = adds[k] || null;
        if (d && a) {
          var pair = inlinePair(d.a, a.b);
          rows.push({ kind: "chg", ai: d.ai, bi: a.bi, aHtml: pair.del, bHtml: pair.add });
        } else if (d) {
          rows.push({ kind: "del", ai: d.ai, bi: "", aHtml: esc(d.a), bHtml: "" });
        } else {
          rows.push({ kind: "add", ai: "", bi: a.bi, aHtml: "", bHtml: esc(a.b) });
        }
      }
    }
    return rows;
  }

  function render() {
    var ignoreWs = wsBtn.getAttribute("aria-pressed") === "true";
    var unified = modeBtn.getAttribute("aria-pressed") === "true";
    var aLines = leftEl.value ? leftEl.value.split("\n") : [];
    var bLines = rightEl.value ? rightEl.value.split("\n") : [];

    var ops = diffSeq(aLines, bLines, function (x, y) { return norm(x, ignoreWs) === norm(y, ignoreWs); });
    lastOps = ops;

    var added = 0, removed = 0, same = 0;
    ops.forEach(function (op) {
      if (op.type === "add") added++;
      else if (op.type === "del") removed++;
      else same++;
    });

    if (added === 0 && removed === 0) {
      countEl.textContent = S.identical;
    } else {
      countEl.textContent = fill(S.summary, { add: added, del: removed, same: same });
    }

    var rows = buildRows(ops);
    if (!rows.length) {
      outEl.innerHTML = '<p class="diff-empty">' + esc(S.empty) + "</p>";
    } else if (unified) {
      var uHtml = '<table class="diff-table is-unified"><tbody>';
      rows.forEach(function (r) {
        if (r.kind === "eq") {
          uHtml += '<tr><td class="diff-ln">' + r.ai + '</td><td class="diff-ln">' + r.bi + '</td><td class="diff-sign"></td><td class="diff-txt">' + r.aHtml + "</td></tr>";
        } else {
          if (r.ai) uHtml += '<tr class="is-del"><td class="diff-ln">' + r.ai + '</td><td class="diff-ln"></td><td class="diff-sign">−</td><td class="diff-txt">' + r.aHtml + "</td></tr>";
          if (r.bi) uHtml += '<tr class="is-add"><td class="diff-ln"></td><td class="diff-ln">' + r.bi + '</td><td class="diff-sign">+</td><td class="diff-txt">' + r.bHtml + "</td></tr>";
        }
      });
      uHtml += "</tbody></table>";
      outEl.innerHTML = uHtml;
    } else {
      var sHtml = '<table class="diff-table is-split"><tbody>';
      rows.forEach(function (r) {
        var lc = r.kind === "del" || r.kind === "chg" ? "is-del" : (r.kind === "add" ? "is-empty" : "");
        var rc = r.kind === "add" || r.kind === "chg" ? "is-add" : (r.kind === "del" ? "is-empty" : "");
        sHtml += '<tr><td class="diff-ln ' + lc + '">' + r.ai + '</td><td class="diff-txt ' + lc + '">' + r.aHtml +
          '</td><td class="diff-ln ' + rc + '">' + r.bi + '</td><td class="diff-txt ' + rc + '">' + r.bHtml + "</td></tr>";
      });
      sHtml += "</tbody></table>";
      outEl.innerHTML = sHtml;
    }

    if (edited) store();
  }

  function store() {
    try {
      localStorage.setItem(DRAFT_KEY, JSON.stringify({ left: leftEl.value, right: rightEl.value }));
    } catch (e) {
      try { localStorage.removeItem(DRAFT_KEY); } catch (e2) {}
    }
  }

  function unifiedPatch() {
    var out = ["--- original.md", "+++ revised.md"];
    lastOps.forEach(function (op) {
      if (op.type === "eq") out.push(" " + op.a);
      else if (op.type === "del") out.push("-" + op.a);
      else out.push("+" + op.b);
    });
    return out.join("\n");
  }

  function onInput() {
    edited = true;
    undoBtn.hidden = true;
    lastCleared = null;
    if (statusEl.textContent) say("");
    render();
  }

  leftEl.addEventListener("input", onInput);
  rightEl.addEventListener("input", onInput);

  modeBtn.addEventListener("click", function () {
    var next = modeBtn.getAttribute("aria-pressed") !== "true";
    modeBtn.setAttribute("aria-pressed", String(next));
    render();
  });

  wsBtn.addEventListener("click", function () {
    var next = wsBtn.getAttribute("aria-pressed") !== "true";
    wsBtn.setAttribute("aria-pressed", String(next));
    render();
  });

  document.getElementById("diff-swap").addEventListener("click", function () {
    var tmp = leftEl.value;
    leftEl.value = rightEl.value;
    rightEl.value = tmp;
    edited = true;
    leftEl.dispatchEvent(new Event("input", { bubbles: true }));
    rightEl.dispatchEvent(new Event("input", { bubbles: true }));
    say(S.swapped);
  });

  undoBtn.addEventListener("click", function () {
    if (!lastCleared) return;
    leftEl.value = lastCleared.left;
    rightEl.value = lastCleared.right;
    lastCleared = null;
    undoBtn.hidden = true;
    edited = true;
    leftEl.dispatchEvent(new Event("input", { bubbles: true }));
    rightEl.dispatchEvent(new Event("input", { bubbles: true }));
    say("");
  });

  tool.querySelector(".tool-actions").addEventListener("click", function (e) {
    var btn = e.target.closest("[data-action]");
    if (!btn) return;
    var act = btn.dataset.action;
    if (act === "copy") {
      navigator.clipboard.writeText(unifiedPatch()).then(function () {
        say(S.copied);
        track("tool_copy", { tool: "markdown-diff", kind: "diff" });
      }, function () { say(S.copyFailed); });
    } else if (act === "clear") {
      if (!leftEl.value && !rightEl.value) return;
      lastCleared = { left: leftEl.value, right: rightEl.value };
      leftEl.value = "";
      rightEl.value = "";
      edited = true;
      leftEl.dispatchEvent(new Event("input", { bubbles: true }));
      rightEl.dispatchEvent(new Event("input", { bubbles: true }));
      undoBtn.hidden = false;
      say(S.cleared);
    }
  });

  try {
    var raw = localStorage.getItem(DRAFT_KEY);
    if (raw) {
      var parsed = JSON.parse(raw);
      if (parsed && typeof parsed.left === "string" && typeof parsed.right === "string") {
        leftEl.value = parsed.left;
        rightEl.value = parsed.right;
        leftEl.dispatchEvent(new Event("input", { bubbles: true }));
        rightEl.dispatchEvent(new Event("input", { bubbles: true }));
      }
    }
  } catch (e) {}

  render();
})();
