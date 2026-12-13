// Pure-JavaScript cleaner for Roam Research, Notion, Logseq and Obsidian
// Markdown exports, plus a small zero-dependency ZIP reader/writer so a whole
// Notion or Roam archive can be cleaned locally in the browser.
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.MiaoYanNotesCleaner = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  var MONTHS = {
    january: "01", jan: "01",
    february: "02", feb: "02",
    march: "03", mar: "03",
    april: "04", apr: "04",
    may: "05",
    june: "06", jun: "06",
    july: "07", jul: "07",
    august: "08", aug: "08",
    september: "09", sep: "09", sept: "09",
    october: "10", oct: "10",
    november: "11", nov: "11",
    december: "12", dec: "12",
  };

  var IMAGE_EXT_RE = /\.(png|jpe?g|gif|webp|svg|avif|bmp|ico|heic|tiff?)$/i;
  var NOTION_UUID_SUFFIX_RE = /[ \t]+[0-9a-f]{32}$/i;
  var NOTION_UUID_PATH_RE = /([0-9a-f]{32})$/i;
  var ROAM_DATE_RE = /^(January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)\s+(\d{1,2})(?:st|nd|rd|th)?,\s*(\d{4})$/i;

  function pad2(n) {
    return n < 10 ? "0" + n : String(n);
  }

  function parseRoamDate(str) {
    var m = ROAM_DATE_RE.exec(String(str || "").trim());
    if (!m) return null;
    var month = MONTHS[m[1].toLowerCase()];
    var day = parseInt(m[2], 10);
    if (!month || day < 1 || day > 31) return null;
    return m[3] + "-" + month + "-" + pad2(day);
  }

  function stripNotionUUID(segment) {
    var s = String(segment || "");
    if (!NOTION_UUID_SUFFIX_RE.test(s)) return s;
    var cleaned = s.replace(NOTION_UUID_SUFFIX_RE, "").trim();
    return cleaned || s;
  }

  function cleanFileName(name) {
    var raw = String(name || "").trim();
    if (!raw) return "note.md";
    var dot = raw.lastIndexOf(".");
    var stem = dot > 0 ? raw.slice(0, dot) : raw;
    var ext = dot > 0 ? raw.slice(dot) : "";
    var isMd = /^\.(md|markdown|mdown|mkd|txt)$/i.test(ext);
    stem = stripNotionUUID(stem);
    if (isMd) {
      var iso = parseRoamDate(stem);
      if (iso) stem = iso;
    }
    stem = stem.replace(/[\\/:*?"<>|]+/g, " ").replace(/\s+/g, " ").trim() || "note";
    return stem + ext;
  }

  function detectSource(text) {
    var s = String(text || "");
    if (/\{\{\s*\[\[?(?:TODO|DONE)\]?\]\s*\}\}|\^\^[^\n]+\^\^|#\[\[[^\]]+\]\]|\(\([A-Za-z0-9_-]{9}\)\)/.test(s)) {
      return "roam";
    }
    if (/<aside[\s>]/i.test(s) || /%20[0-9a-f]{32}(?:\.md|\/)/i.test(s) || / [0-9a-f]{32}\.md\)/i.test(s)) {
      return "notion";
    }
    if (/^[ \t]*(?:id|collapsed|logseq\.[a-z-]+)::/m.test(s) || /^[ \t]*[-*]\s+(?:TODO|DOING|DONE|LATER|NOW)\s+/m.test(s) || /!\[\[[^\]]+\]\]|\[\[[^\]|]+#\^[A-Za-z0-9_-]+\]\]/.test(s)) {
      return "logseq";
    }
    return "generic";
  }

  function decodeURISafe(str) {
    try {
      return decodeURIComponent(str);
    } catch (e) {
      return str;
    }
  }

  function encodePathSegmentSafe(str) {
    return String(str).split("/").map(function (seg) {
      return encodeURIComponent(seg).replace(/%2F/g, "/");
    }).join("/");
  }

  function calloutKind(body) {
    var s = body.trim();
    if (/^(?:💡|👉|✨|🚀)/.test(s)) return { kind: "TIP", text: s.replace(/^(?:💡|👉|✨|🚀)\s*/, "") };
    if (/^(?:⚠️|⚠|🚨|❗|⚡)/.test(s)) return { kind: "WARNING", text: s.replace(/^(?:⚠️|⚠|🚨|❗|⚡)\s*/, "") };
    if (/^(?:🔥|🛑|❌|🚫)/.test(s)) return { kind: "CAUTION", text: s.replace(/^(?:🔥|🛑|❌|🚫)\s*/, "") };
    if (/^(?:📌|⭐|📣|🎯)/.test(s)) return { kind: "IMPORTANT", text: s.replace(/^(?:📌|⭐|📣|🎯)\s*/, "") };
    if (/^(?:ℹ️|ℹ|📝|💬|📎)/.test(s)) return { kind: "NOTE", text: s.replace(/^(?:ℹ️|ℹ|📝|💬|📎)\s*/, "") };
    return { kind: "NOTE", text: s };
  }

  // Split text into segments so fenced code blocks are never altered.
  function splitFences(text) {
    var lines = String(text || "").replace(/\r\n?/g, "\n").split("\n");
    var segments = [];
    var buf = [];
    var inFence = false;
    var fenceChar = "";
    var fenceLen = 0;

    function flush(isCode) {
      if (!buf.length) return;
      segments.push({ code: isCode, text: buf.join("\n") });
      buf = [];
    }

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      if (!inFence) {
        var open = /^[ \t]{0,3}(`{3,}|~{3,})/.exec(line);
        if (open) {
          flush(false);
          inFence = true;
          fenceChar = open[1][0];
          fenceLen = open[1].length;
          buf.push(line);
          continue;
        }
        buf.push(line);
      } else {
        buf.push(line);
        var close = /^[ \t]{0,3}(`{3,}|~{3,})[ \t]*$/.exec(line);
        if (close && close[1][0] === fenceChar && close[1].length >= fenceLen) {
          flush(true);
          inFence = false;
          fenceChar = "";
          fenceLen = 0;
        }
      }
    }
    flush(inFence);
    return segments;
  }

  // Protect inline code spans (`...`) inside one text block.
  function transformOutsideInlineCode(text, fn) {
    var out = "";
    var i = 0;
    var n = text.length;
    var plainStart = 0;

    while (i < n) {
      if (text[i] === "`") {
        var tickCount = 1;
        while (i + tickCount < n && text[i + tickCount] === "`") tickCount++;
        var closer = text.indexOf(new Array(tickCount + 1).join("`"), i + tickCount);
        if (closer !== -1) {
          if (i > plainStart) out += fn(text.slice(plainStart, i));
          out += text.slice(i, closer + tickCount);
          i = closer + tickCount;
          plainStart = i;
          continue;
        }
        i += tickCount;
      } else {
        i++;
      }
    }
    if (plainStart < n) out += fn(text.slice(plainStart));
    return out;
  }

  function flattenOutlinerLines(text) {
    var lines = text.split("\n");
    var bulletLines = 0;
    var nonEmpty = 0;
    for (var i = 0; i < lines.length; i++) {
      var l = lines[i];
      if (!l.trim()) continue;
      nonEmpty++;
      if (/^[ \t]*[-*]\s+/.test(l)) bulletLines++;
    }
    // Only flatten when the chunk actually looks like an outliner export.
    if (nonEmpty === 0 || bulletLines / nonEmpty < 0.45) {
      return { text: text, flattened: 0 };
    }

    var indentUnit = 4;
    for (var j = 0; j < lines.length; j++) {
      var m = /^( +)[-*]\s+/.exec(lines[j]);
      if (m && m[1].length >= 2 && m[1].length < indentUnit) {
        indentUnit = m[1].length;
      }
    }

    var out = [];
    var flattened = 0;
    for (var k = 0; k < lines.length; k++) {
      var line = lines[k];
      if (/^[-*]\s+\[[ xX]\]\s+/.test(line)) {
        out.push(line);
      } else if (/^[-*]\s+/.test(line)) {
        var rest = line.replace(/^[-*]\s+/, "");
        out.push(rest);
        flattened++;
      } else if (/^\t+/.test(line)) {
        out.push(line.slice(1));
        flattened++;
      } else if (line.indexOf(new Array(indentUnit + 1).join(" ")) === 0) {
        out.push(line.slice(indentUnit));
        flattened++;
      } else {
        out.push(line);
      }
    }
    return { text: out.join("\n"), flattened: flattened };
  }

  function cleanNote(input, opts) {
    var options = opts || {};
    var source = options.source && options.source !== "auto" ? options.source : detectSource(input);
    var useWikilinks = options.wikilinks !== false;
    var flattenBullets = !!options.flattenBullets;
    var imageFolder = typeof options.imageFolder === "string" ? options.imageFolder : "i";
    var rewriteNotionImages = options.rewriteNotionImages !== false;

    var stats = {
      source: source,
      tasks: 0,
      links: 0,
      dates: 0,
      callouts: 0,
      highlights: 0,
      embeds: 0,
      properties: 0,
      images: 0,
      flattened: 0,
      blockRefs: 0,
      remoteImages: 0,
    };

    var segments = splitFences(input);
    var cleanedSegments = segments.map(function (seg) {
      if (seg.code) return seg.text;
      var s = seg.text;

      // 1. Notion <aside> callouts -> GitHub / MiaoYan callout blockquotes.
      s = s.replace(/<aside\b[^>]*>([\s\S]*?)<\/aside>/gi, function (_, inner) {
        stats.callouts++;
        var stripped = inner
          .replace(/<img\b[^>]*notion\.so\/icons\/[^>]*>/gi, "")
          .replace(/^\s*\n|\n\s*$/g, "")
          .trim();
        var info = calloutKind(stripped);
        var bodyLines = info.text.split("\n").map(function (line) {
          var t = line.trim();
          return t ? "> " + t : ">";
        });
        return "> [!" + info.kind + "]\n" + bodyLines.join("\n");
      });

      // 2. Line-level rules: Logseq properties, Roam & Logseq tasks.
      var lines = s.split("\n");
      var keptLines = [];
      for (var i = 0; i < lines.length; i++) {
        var line = lines[i];

        // Drop Logseq internal block properties (id::, collapsed::, logseq.*::)
        if (/^[ \t]*(?:id|collapsed|heading|logseq\.[a-z-]+)::[ \t]*.*$/i.test(line)) {
          stats.properties++;
          continue;
        }

        // Roam tasks at the start of a block: "- {{[[TODO]]}} task" or "{{[[TODO]]}} task"
        if (/^[ \t]*(?:[-*]\s+)?\{\{\s*\[\[?(?:TODO|DONE)\]?\]\s*\}\}/i.test(line)) {
          line = line.replace(/^([ \t]*[-*]\s+)\{\{\s*\[\[?TODO\]?\]\s*\}\}\s*/i, function (_, prefix) {
            stats.tasks++;
            return prefix + "[ ] ";
          });
          line = line.replace(/^([ \t]*[-*]\s+)\{\{\s*\[\[?DONE\]?\]\s*\}\}\s*/i, function (_, prefix) {
            stats.tasks++;
            return prefix + "[x] ";
          });
          line = line.replace(/^([ \t]*)\{\{\s*\[\[?TODO\]?\]\s*\}\}\s*/i, function (_, indent) {
            stats.tasks++;
            return indent + "- [ ] ";
          });
          line = line.replace(/^([ \t]*)\{\{\s*\[\[?DONE\]?\]\s*\}\}\s*/i, function (_, indent) {
            stats.tasks++;
            return indent + "- [x] ";
          });
        }

        // Logseq tasks: "- TODO task" / "- DOING task" / "- DONE task"
        if (/^[ \t]*[-*]\s+(?:TODO|DOING|NOW|LATER|WAITING|DONE|CANCELED)\s+/.test(line)) {
          line = line.replace(/^([ \t]*[-*]\s+)(?:TODO|DOING|NOW|LATER|WAITING)\s+/, function (_, prefix) {
            stats.tasks++;
            return prefix + "[ ] ";
          });
          line = line.replace(/^([ \t]*[-*]\s+)(?:DONE|CANCELED)\s+/, function (_, prefix) {
            stats.tasks++;
            return prefix + "[x] ";
          });
        }

        // Roam attribute lines "Author:: value" -> "**Author:** value" (skip URLs like http::)
        if (/^([ \t]*(?:[-*]\s+)?)([A-Za-z\u4e00-\u9fff][A-Za-z0-9_\u4e00-\u9fff -]{0,30})::[ \t]+(.+)$/.test(line)) {
          line = line.replace(/^([ \t]*(?:[-*]\s+)?)([A-Za-z\u4e00-\u9fff][A-Za-z0-9_\u4e00-\u9fff -]{0,30})::[ \t]+(.+)$/, function (_, prefix, key, val) {
            if (/^https?$/i.test(key)) return _;
            stats.properties++;
            return prefix + "**" + key.trim() + ":** " + val;
          });
        }

        keptLines.push(line);
      }
      s = keptLines.join("\n");

      // 3. Inline syntax transformations (skipping inline code spans).
      s = transformOutsideInlineCode(s, function (chunk) {
        // Roam #[[Multi-word tag]] -> [[Multi-word tag]]
        chunk = chunk.replace(/#\[\[([^\]]+)\]\]/g, function (_, page) {
          stats.links++;
          return "[[" + page.trim() + "]]";
        });

        // Roam ^^highlight^^ -> ==highlight==
        chunk = chunk.replace(/\^\^([^\n^]+)\^\^/g, function (_, inner) {
          stats.highlights++;
          return "==" + inner + "==";
        });

        // Obsidian embeds: ![[image.png|400]] or ![[Note]]
        chunk = chunk.replace(/!\[\[([^\]|#]+)(?:#[^\]|]+)?(?:\|([^\]]+))?\]\]/g, function (_, target, alias) {
          var cleanTarget = target.trim();
          stats.embeds++;
          if (IMAGE_EXT_RE.test(cleanTarget)) {
            var base = cleanTarget.split("/").pop();
            var alt = alias && !/^\d+(?:x\d+)?$/.test(alias.trim()) ? alias.trim() : base;
            var dest = imageFolder ? imageFolder + "/" + encodeURIComponent(base) : encodeURIComponent(base);
            stats.images++;
            return "![" + alt + "](" + dest + ")";
          }
          return alias ? "[[" + cleanTarget + "|" + alias.trim() + "]]" : "[[" + cleanTarget + "]]";
        });

        // Obsidian block links: [[Note#^block-id]] -> [[Note]]
        chunk = chunk.replace(/\[\[([^\]|#]+)#\^[A-Za-z0-9_-]+(?:\|([^\]]+))?\]\]/g, function (_, target, alias) {
          stats.links++;
          return alias ? "[[" + target.trim() + "|" + alias.trim() + "]]" : "[[" + target.trim() + "]]";
        });

        // Roam natural-language date wikilinks: [[January 2nd, 2026]] -> [[2026-01-02]]
        chunk = chunk.replace(/\[\[([^\]]+)\]\]/g, function (full, inner) {
          var parts = inner.split("|");
          var iso = parseRoamDate(parts[0]);
          if (!iso) return full;
          stats.dates++;
          return parts.length > 1 ? "[[" + iso + "|" + parts.slice(1).join("|") + "]]" : "[[" + iso + "]]";
        });

        // Notion relative images: ![alt](Page%20Name%20<32hex>/photo.png) -> ![alt](i/photo.png)
        if (rewriteNotionImages) {
          chunk = chunk.replace(/!\[([^\]]*)\]\(([^)\s]+)\)/g, function (full, alt, href) {
            if (/^https?:\/\//i.test(href) || /^data:/i.test(href)) {
              if (/firebasestorage\.googleapis\.com/i.test(href)) {
                stats.remoteImages++;
              }
              return full;
            }
            var decoded = decodeURISafe(href);
            var segs = decoded.split("/");
            var hasNotionDir = segs.length > 1 && segs.slice(0, -1).some(function (seg) {
              return NOTION_UUID_SUFFIX_RE.test(seg) || NOTION_UUID_PATH_RE.test(seg);
            });
            if (!hasNotionDir) return full;
            var fileBase = segs[segs.length - 1];
            stats.images++;
            var target = imageFolder ? imageFolder + "/" + encodeURIComponent(fileBase) : encodeURIComponent(fileBase);
            return "![" + (alt || fileBase) + "](" + target + ")";
          });
        } else {
          // Still count Firebase remote images for warnings.
          chunk.replace(/!\[[^\]]*\]\((https?:\/\/firebasestorage\.googleapis\.com[^)]+)\)/gi, function () {
            stats.remoteImages++;
            return "";
          });
        }

        // Notion relative .md links with 32-hex UUIDs:
        // [Subpage](Folder%20UUID/Subpage%20<32hex>.md) -> [[Subpage]] or [Subpage](Folder/Subpage.md)
        chunk = chunk.replace(/(^|[^!])\[([^\]]+)\]\(([^)\s]+\.md)\)/g, function (full, lead, label, href) {
          if (/^https?:\/\//i.test(href)) return full;
          var decoded = decodeURISafe(href);
          var segs = decoded.split("/");
          var hasUuid = segs.some(function (seg) {
            var stem = seg.replace(/\.md$/i, "");
            return NOTION_UUID_SUFFIX_RE.test(stem);
          });
          if (!hasUuid) return full;
          stats.links++;
          var cleanedSegs = segs.map(function (seg, idx) {
            if (idx === segs.length - 1) return cleanFileName(seg);
            return stripNotionUUID(seg);
          });
          var title = cleanedSegs[cleanedSegs.length - 1].replace(/\.md$/i, "");
          if (useWikilinks) {
            var cleanLabel = label.trim();
            if (!cleanLabel || cleanLabel.toLowerCase() === title.toLowerCase()) {
              return lead + "[[" + title + "]]";
            }
            return lead + "[[" + title + "|" + cleanLabel + "]]";
          }
          return lead + "[" + label + "](" + encodePathSegmentSafe(cleanedSegs.join("/")) + ")";
        });

        // Count unresolved Roam block references ((9-char-id))
        var refs = chunk.match(/\(\([A-Za-z0-9_-]{8,12}\)\)/g);
        if (refs) stats.blockRefs += refs.length;

        return chunk;
      });

      // 4. Optional top-level outliner bullet flattening.
      if (flattenBullets) {
        var flat = flattenOutlinerLines(s);
        s = flat.text;
        stats.flattened += flat.flattened;
      }

      return s;
    });

    var output = cleanedSegments.join("\n").replace(/\n{3,}/g, "\n\n").replace(/[ \t]+$/gm, "");
    var totalChanges =
      stats.tasks + stats.links + stats.dates + stats.callouts +
      stats.highlights + stats.embeds + stats.properties + stats.images + stats.flattened;
    stats.totalChanges = totalChanges;

    return { text: output, stats: stats };
  }

  // ---- Minimal zero-dependency ZIP reader & STORE writer --------------------------

  var CRC_TABLE = (function () {
    var t = new Uint32Array(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      t[n] = c >>> 0;
    }
    return t;
  })();

  function crc32(bytes) {
    var c = 0xffffffff;
    for (var i = 0; i < bytes.length; i++) {
      c = CRC_TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
    }
    return (c ^ 0xffffffff) >>> 0;
  }

  function inflateRaw(compressed) {
    if (typeof DecompressionStream !== "undefined") {
      var ds = new DecompressionStream("deflate-raw");
      var writer = ds.writable.getWriter();
      writer.write(compressed);
      writer.close();
      return new Response(ds.readable).arrayBuffer().then(function (ab) {
        return new Uint8Array(ab);
      });
    }
    if (typeof require === "function") {
      var zlib = require("zlib");
      return Promise.resolve(new Uint8Array(zlib.inflateRawSync(compressed)));
    }
    return Promise.reject(new Error("DecompressionStream unavailable"));
  }

  function readZip(arrayBuffer) {
    var bytes = arrayBuffer instanceof Uint8Array ? arrayBuffer : new Uint8Array(arrayBuffer);
    var view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    var dec = new TextDecoder("utf-8");

    // Locate End of Central Directory (EOCD) signature 0x06054b50
    var eocd = -1;
    var minOffset = Math.max(0, bytes.length - 65557);
    for (var i = bytes.length - 22; i >= minOffset; i--) {
      if (view.getUint32(i, true) === 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd === -1) return Promise.reject(new Error("Invalid ZIP archive"));

    var entryCount = view.getUint16(eocd + 10, true);
    var cdOffset = view.getUint32(eocd + 16, true);
    var pos = cdOffset;
    var tasks = [];

    for (var idx = 0; idx < entryCount; idx++) {
      if (pos + 46 > bytes.length || view.getUint32(pos, true) !== 0x02014b50) {
        return Promise.reject(new Error("Corrupt ZIP central directory"));
      }
      var method = view.getUint16(pos + 10, true);
      var compSize = view.getUint32(pos + 20, true);
      var nameLen = view.getUint16(pos + 28, true);
      var extraLen = view.getUint16(pos + 30, true);
      var commentLen = view.getUint16(pos + 32, true);
      var localOffset = view.getUint32(pos + 42, true);
      var name = dec.decode(bytes.subarray(pos + 46, pos + 46 + nameLen));
      pos += 46 + nameLen + extraLen + commentLen;

      if (name.endsWith("/")) continue;
      if (localOffset + 30 > bytes.length || view.getUint32(localOffset, true) !== 0x04034b50) continue;
      var lNameLen = view.getUint16(localOffset + 26, true);
      var lExtraLen = view.getUint16(localOffset + 28, true);
      var dataStart = localOffset + 30 + lNameLen + lExtraLen;
      var rawSlice = bytes.subarray(dataStart, dataStart + compSize);

      (function (entryName, entryMethod, slice) {
        if (entryMethod === 0) {
          tasks.push(Promise.resolve({ name: entryName, data: new Uint8Array(slice) }));
        } else if (entryMethod === 8) {
          tasks.push(inflateRaw(slice).then(function (out) {
            return { name: entryName, data: out };
          }));
        }
      })(name, method, rawSlice);
    }

    return Promise.all(tasks);
  }

  function writeZip(entries) {
    var enc = new TextEncoder();
    var localParts = [];
    var centralParts = [];
    var offset = 0;

    for (var i = 0; i < entries.length; i++) {
      var nameBytes = enc.encode(entries[i].name);
      var dataBytes = entries[i].data instanceof Uint8Array ? entries[i].data : enc.encode(String(entries[i].data));
      var crc = crc32(dataBytes);

      var local = new Uint8Array(30 + nameBytes.length);
      var lv = new DataView(local.buffer);
      lv.setUint32(0, 0x04034b50, true);
      lv.setUint16(4, 20, true);
      lv.setUint16(6, 0x0800, true); // UTF-8
      lv.setUint16(8, 0, true); // STORE
      lv.setUint32(14, crc, true);
      lv.setUint32(18, dataBytes.length, true);
      lv.setUint32(22, dataBytes.length, true);
      lv.setUint16(26, nameBytes.length, true);
      local.set(nameBytes, 30);

      var central = new Uint8Array(46 + nameBytes.length);
      var cv = new DataView(central.buffer);
      cv.setUint32(0, 0x02014b50, true);
      cv.setUint16(4, 20, true);
      cv.setUint16(6, 20, true);
      cv.setUint16(8, 0x0800, true); // UTF-8
      cv.setUint16(10, 0, true); // STORE
      cv.setUint32(16, crc, true);
      cv.setUint32(20, dataBytes.length, true);
      cv.setUint32(24, dataBytes.length, true);
      cv.setUint16(28, nameBytes.length, true);
      cv.setUint32(42, offset, true);
      central.set(nameBytes, 46);

      localParts.push(local, dataBytes);
      centralParts.push(central);
      offset += local.length + dataBytes.length;
    }

    var cdSize = centralParts.reduce(function (sum, part) { return sum + part.length; }, 0);
    var eocd = new Uint8Array(22);
    var ev = new DataView(eocd.buffer);
    ev.setUint32(0, 0x06054b50, true);
    ev.setUint16(8, entries.length, true);
    ev.setUint16(10, entries.length, true);
    ev.setUint32(12, cdSize, true);
    ev.setUint32(16, offset, true);

    var total = offset + cdSize + eocd.length;
    var out = new Uint8Array(total);
    var cursor = 0;
    for (var j = 0; j < localParts.length; j++) {
      out.set(localParts[j], cursor);
      cursor += localParts[j].length;
    }
    for (var k = 0; k < centralParts.length; k++) {
      out.set(centralParts[k], cursor);
      cursor += centralParts[k].length;
    }
    out.set(eocd, cursor);
    return out;
  }

  function cleanArchive(arrayBuffer, opts) {
    var dec = new TextDecoder("utf-8");
    var enc = new TextEncoder();

    function extractAll(buf, depth) {
      return readZip(buf).then(function (entries) {
        var filtered = entries.filter(function (e) {
          return !/^__MACOSX\//.test(e.name) && !/(^|\/)\.DS_Store$/.test(e.name);
        });
        // Notion frequently wraps ExportPart-1.zip inside an outer export zip.
        var nestedZips = filtered.filter(function (e) { return /\.zip$/i.test(e.name); });
        if (depth < 2 && nestedZips.length > 0 && nestedZips.length === filtered.length) {
          return Promise.all(nestedZips.map(function (z) {
            return extractAll(z.data, depth + 1);
          })).then(function (lists) {
            var merged = [];
            lists.forEach(function (list) { merged = merged.concat(list); });
            return merged;
          });
        }
        return filtered;
      });
    }

    return extractAll(arrayBuffer, 0).then(function (entries) {
      var usedPaths = Object.create(null);
      var outEntries = [];
      var summary = {
        notes: 0,
        images: 0,
        csvs: 0,
        other: 0,
        totalChanges: 0,
        blockRefs: 0,
        remoteImages: 0,
        previewName: "",
        previewInput: "",
        previewOutput: "",
      };

      function uniquePath(path) {
        if (!usedPaths[path]) {
          usedPaths[path] = 1;
          return path;
        }
        var dot = path.lastIndexOf(".");
        var slash = path.lastIndexOf("/");
        var hasExt = dot > slash;
        var stem = hasExt ? path.slice(0, dot) : path;
        var ext = hasExt ? path.slice(dot) : "";
        var n = 2;
        while (usedPaths[stem + " " + n + ext]) n++;
        var candidate = stem + " " + n + ext;
        usedPaths[candidate] = 1;
        return candidate;
      }

      // First pass: identify Notion companion asset directories (dir with UUID suffix)
      // so images inside "Parent/Page Name <uuid>/photo.png" move to "Parent/i/photo.png".
      for (var i = 0; i < entries.length; i++) {
        var entry = entries[i];
        var rawSegs = entry.name.replace(/^\/+/, "").split("/").filter(Boolean);
        if (!rawSegs.length) continue;
        var fileSeg = rawSegs[rawSegs.length - 1];
        var dirSegs = rawSegs.slice(0, -1);
        var isMd = /\.(md|markdown|mdown|mkd)$/i.test(fileSeg);
        var isCsv = /\.csv$/i.test(fileSeg);
        var isImg = IMAGE_EXT_RE.test(fileSeg);

        var cleanDirs = dirSegs.map(stripNotionUUID).filter(Boolean);
        var cleanFile = cleanFileName(fileSeg);

        if (isImg && dirSegs.length > 0 && (NOTION_UUID_SUFFIX_RE.test(dirSegs[dirSegs.length - 1]) || NOTION_UUID_PATH_RE.test(dirSegs[dirSegs.length - 1]))) {
          // Move Notion page-folder image into sibling i/ folder for MiaoYan.
          var parentDirs = cleanDirs.slice(0, -1);
          parentDirs.push("i");
          var imgPath = uniquePath(parentDirs.concat(fileSeg).join("/"));
          outEntries.push({ name: imgPath, data: entry.data });
          summary.images++;
          continue;
        }

        var finalPath = uniquePath(cleanDirs.concat(cleanFile).join("/"));
        if (isMd) {
          var rawText = dec.decode(entry.data).replace(/^\ufeff/, "");
          var res = cleanNote(rawText, opts);
          outEntries.push({ name: finalPath, data: enc.encode(res.text) });
          summary.notes++;
          summary.totalChanges += res.stats.totalChanges;
          summary.blockRefs += res.stats.blockRefs;
          summary.remoteImages += res.stats.remoteImages;
          if (!summary.previewName) {
            summary.previewName = finalPath;
            summary.previewInput = rawText;
            summary.previewOutput = res.text;
          }
        } else if (isCsv) {
          outEntries.push({ name: finalPath, data: entry.data });
          summary.csvs++;
        } else {
          outEntries.push({ name: finalPath, data: entry.data });
          if (isImg) summary.images++;
          else summary.other++;
        }
      }

      return {
        zipBytes: writeZip(outEntries),
        entries: outEntries,
        summary: summary,
      };
    });
  }

  return {
    cleanNote: cleanNote,
    cleanFileName: cleanFileName,
    parseRoamDate: parseRoamDate,
    detectSource: detectSource,
    readZip: readZip,
    writeZip: writeZip,
    cleanArchive: cleanArchive,
  };
});
