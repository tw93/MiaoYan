// Roam, Notion & Logseq to standard Markdown cleaner page.
// Cleans single pasted/opened notes live and batch-cleans exported .zip
// archives 100% locally in the browser with zero uploads.
(function () {
  "use strict";

  var cleaner = window.MiaoYanNotesCleaner;
  var data = JSON.parse(document.getElementById("notes-data").textContent);
  var S = data.strings;
  var SAMPLES = data.samples;
  var TEXT_FILES = { md: 1, markdown: 1, mdown: 1, mkd: 1, txt: 1 };
  var MAX_TEXT_BYTES = 5 * 1024 * 1024;
  var MAX_ZIP_BYTES = 60 * 1024 * 1024;

  var tool = document.getElementById("notes-tool");
  var code = document.getElementById("notes-code");
  var output = document.getElementById("notes-output");
  var status = document.getElementById("notes-status");
  var fileInput = document.getElementById("notes-file");
  var presetSelect = document.getElementById("notes-preset");
  var flattenBtn = document.getElementById("notes-flatten");
  var wikilinksBtn = document.getElementById("notes-wikilinks");
  var downloadBtn = tool.querySelector('[data-action="download"]');

  var activePreset = "roam";
  var flattenBullets = true;
  var useWikilinks = true;
  var fileName = "";
  var fileCRLF = false;
  var fileBOM = false;
  var zipResult = null;
  var zipDownloadName = "";
  var edited = false;
  var timer = 0;
  var opening = 0;

  function track(name, params) {
    if (typeof window.gtag === "function") window.gtag("event", name, params || {});
  }

  function say(text) {
    status.textContent = text || "";
  }

  function fmt(template, map) {
    return String(template).replace(/\{(\w+)\}/g, function (_, k) {
      return map[k] != null ? String(map[k]) : "";
    });
  }

  function syncDownloadLabel() {
    if (!downloadBtn) return;
    downloadBtn.textContent = zipResult ? S.downloadZip : S.downloadMd;
  }

  function plural(template, n) {
    var s = fmt(template, { n: n });
    if (n === 1) {
      s = s.replace(/\btasks\b/, "task").replace(/\blinks\b/, "link").replace(/\bdates\b/, "date").replace(/\bcallouts\b/, "callout").replace(/\bimages\b/, "image");
    }
    return s;
  }

  function buildStatus(stats) {
    var parts = [];
    if (stats.totalChanges === 0) {
      parts.push(S.clean);
    } else if (stats.totalChanges === 1) {
      parts.push(S.changedOne);
    } else {
      parts.push(fmt(S.changed, { n: stats.totalChanges }));
    }
    var details = [];
    if (stats.tasks) details.push(plural(S.statTasks, stats.tasks));
    if (stats.links) details.push(plural(S.statLinks, stats.links));
    if (stats.dates) details.push(plural(S.statDates, stats.dates));
    if (stats.callouts) details.push(plural(S.statCallouts, stats.callouts));
    if (stats.images) details.push(plural(S.statImages, stats.images));
    if (details.length) parts.push(details.join(", ") + ".");
    if (stats.blockRefs) parts.push(fmt(S.warnRefs, { n: stats.blockRefs }));
    if (stats.remoteImages) parts.push(fmt(S.warnRemote, { n: stats.remoteImages }));
    return parts.join(" ");
  }

  function render() {
    timer = 0;
    zipResult = null;
    zipDownloadName = "";
    syncDownloadLabel();
    var res = cleaner.cleanNote(code.value, {
      source: "auto",
      flattenBullets: flattenBullets,
      wikilinks: useWikilinks,
    });
    output.value = res.text;
    say(buildStatus(res.stats));
    if (edited) {
      edited = false;
      track("tool_render", { tool: "notes-to-markdown" });
    }
  }

  function schedule() {
    edited = true;
    if (timer) clearTimeout(timer);
    timer = setTimeout(render, 120);
  }

  code.addEventListener("input", schedule);

  if (presetSelect) {
    presetSelect.addEventListener("change", function () {
      var val = presetSelect.value;
      if (!SAMPLES[val]) return;
      activePreset = val;
      flattenBullets = val === "roam" || val === "logseq";
      flattenBtn.setAttribute("aria-pressed", flattenBullets ? "true" : "false");
      fileName = "";
      code.value = SAMPLES[val];
      code.dispatchEvent(new Event("input"));
    });
  }

  flattenBtn.addEventListener("click", function () {
    flattenBullets = !flattenBullets;
    flattenBtn.setAttribute("aria-pressed", flattenBullets ? "true" : "false");
    render();
  });

  wikilinksBtn.addEventListener("click", function () {
    useWikilinks = !useWikilinks;
    wikilinksBtn.setAttribute("aria-pressed", useWikilinks ? "true" : "false");
    render();
  });

  function decodeBuffer(buffer) {
    try {
      return new TextDecoder("utf-8", { fatal: true }).decode(buffer);
    } catch (e) {
      return new TextDecoder("utf-8").decode(buffer);
    }
  }

  function openZipFile(file, mine) {
    if (file.size > MAX_ZIP_BYTES) {
      say(S.zipTooBig);
      return;
    }
    say(S.readingZip);
    file.arrayBuffer().then(function (buffer) {
      if (mine !== opening) return;
      return cleaner.cleanArchive(buffer, {
        source: "auto",
        flattenBullets: flattenBullets,
        wikilinks: useWikilinks,
      });
    }).then(function (res) {
      if (!res || mine !== opening) return;
      zipResult = res;
      var base = file.name.replace(/\.zip$/i, "");
      zipDownloadName = base + "-miaoyan.zip";
      syncDownloadLabel();
      code.value = res.summary.previewInput || "";
      output.value = res.summary.previewOutput || "";
      var s = res.summary;
      var msg = fmt(S.zipDone, {
        notes: s.notes,
        images: s.images,
        changes: s.totalChanges,
      });
      if (s.csvs) msg += " " + fmt(S.zipCsvs, { n: s.csvs });
      if (s.remoteImages) msg += " " + fmt(S.warnRemote, { n: s.remoteImages });
      if (s.blockRefs) msg += " " + fmt(S.warnRefs, { n: s.blockRefs });
      say(msg);
      track("tool_import", { tool: "notes-to-markdown", source: "zip" });
    }).catch(function () {
      if (mine === opening) say(S.zipFailed);
    });
  }

  function openFile(file) {
    var ext = (file.name.split(".").pop() || "").toLowerCase();
    var mine = ++opening;
    if (ext === "zip") {
      openZipFile(file, mine);
      return;
    }
    if (!(ext in TEXT_FILES) || file.size > MAX_TEXT_BYTES || !file.arrayBuffer) {
      say(S.fileType);
      return;
    }
    file.arrayBuffer().then(function (buffer) {
      if (mine !== opening) return;
      var head = new Uint8Array(buffer, 0, Math.min(3, buffer.byteLength));
      fileBOM = head.length === 3 && head[0] === 0xef && head[1] === 0xbb && head[2] === 0xbf;
      var text = decodeBuffer(buffer).replace(/^\ufeff/, "");
      fileCRLF = text.indexOf("\r\n") >= 0 && text.replace(/\r\n/g, "").indexOf("\n") < 0;
      fileName = cleaner.cleanFileName(file.name);
      var detected = cleaner.detectSource(text);
      if (detected === "notion") {
        flattenBullets = false;
        flattenBtn.setAttribute("aria-pressed", "false");
      } else if (detected === "roam" || detected === "logseq") {
        flattenBullets = true;
        flattenBtn.setAttribute("aria-pressed", "true");
      }
      code.value = text;
      edited = true;
      code.scrollTop = 0;
      render();
      var prefix = fileName !== file.name
        ? fmt(S.openedRenamed, { name: file.name, clean: fileName })
        : fmt(S.opened, { name: file.name });
      say(prefix + " " + status.textContent);
      track("tool_import", { tool: "notes-to-markdown", source: "file" });
    }, function () {
      if (mine === opening) say(S.fileType);
    });
  }

  fileInput.addEventListener("change", function () {
    if (fileInput.files[0]) openFile(fileInput.files[0]);
    fileInput.value = "";
  });

  tool.addEventListener("dragover", function (e) {
    if (e.dataTransfer && Array.prototype.indexOf.call(e.dataTransfer.types, "Files") >= 0) {
      e.preventDefault();
      tool.classList.add("is-drop");
    }
  });
  tool.addEventListener("dragleave", function (e) {
    if (!tool.contains(e.relatedTarget)) tool.classList.remove("is-drop");
  });
  tool.addEventListener("drop", function (e) {
    var file = e.dataTransfer && e.dataTransfer.files[0];
    tool.classList.remove("is-drop");
    if (!file) return;
    e.preventDefault();
    openFile(file);
  });

  function copyText(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) return navigator.clipboard.writeText(text);
    return new Promise(function (resolve, reject) {
      var area = document.createElement("textarea");
      area.value = text;
      area.setAttribute("readonly", "");
      area.style.position = "fixed";
      area.style.opacity = "0";
      document.body.appendChild(area);
      area.select();
      var ok = false;
      try { ok = document.execCommand("copy"); } catch (e) { ok = false; }
      area.remove();
      if (ok) resolve(); else reject(new Error("copy"));
    });
  }

  function download() {
    try {
      var blob, name, format;
      if (zipResult) {
        blob = new Blob([zipResult.zipBytes], { type: "application/zip" });
        name = zipDownloadName || "miaoyan-notes.zip";
        format = "zip";
      } else {
        var body = fileCRLF ? output.value.replace(/\n/g, "\r\n") : output.value;
        blob = new Blob([(fileBOM ? "\ufeff" : "") + body], { type: "text/markdown;charset=utf-8" });
        name = fileName && /\.(md|markdown|mdown|mkd|txt)$/i.test(fileName) ? fileName : "cleaned-note.md";
        format = "md";
      }
      var a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = name;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(function () { URL.revokeObjectURL(a.href); }, 1000);
      track("tool_export", { tool: "notes-to-markdown", format: format });
    } catch (e) {
      say(S.exportFailed);
    }
  }

  tool.addEventListener("click", function (e) {
    var button = e.target.closest("[data-action]");
    if (!button) return;
    if (timer) { clearTimeout(timer); render(); }
    var action = button.getAttribute("data-action");
    if (action === "copy") {
      copyText(output.value).then(function () {
        say(S.copied);
        track("tool_copy", { tool: "notes-to-markdown" });
      }, function () { say(S.copyFailed); });
    } else if (action === "download") {
      download();
    }
  });

  render();
})();
