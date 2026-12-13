#!/usr/bin/env node
// Unit tests for assets/tools/notes-to-markdown-core.js
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import zlib from "node:zlib";

const require = createRequire(import.meta.url);
const cleaner = require("../assets/tools/notes-to-markdown-core.js");

// 1. Roam Research tasks, highlights, tags, dates, attributes, bullets, warnings
{
  const input = [
    "- {{[[TODO]]}} Review [[January 2nd, 2026]] notes #[[Product Plan]]",
    "    - {{[[DONE]]}} Highlight ^^local-first Markdown^^",
    "    - Author:: [[Tw93]]",
    "    - Reference ((AbCd12345)) and ![](https://firebasestorage.googleapis.com/v0/b/roam/photo.png)",
    "    - Keep code untouched: `{{[[TODO]]}} ^^raw^^`",
  ].join("\n");
  const res = cleaner.cleanNote(input, { flattenBullets: true, wikilinks: true });
  assert.ok(res.text.includes("- [ ] Review [[2026-01-02]] notes [[Product Plan]]"), res.text);
  assert.ok(res.text.includes("- [x] Highlight ==local-first Markdown=="), res.text);
  assert.ok(res.text.includes("**Author:** [[Tw93]]"), res.text);
  assert.ok(res.text.includes("`{{[[TODO]]}} ^^raw^^`"), "inline code must stay intact");
  assert.equal(res.stats.blockRefs, 1);
  assert.equal(res.stats.remoteImages, 1);
  assert.equal(cleaner.cleanFileName("January 2nd, 2026.md"), "2026-01-02.md");
  assert.equal(cleaner.cleanFileName("December 13th, 2026.md"), "2026-12-13.md");
}

// 2. Notion callouts, UUID links, UUID image folders, filename cleaning
{
  const input = [
    "# Weekly Plan",
    "",
    "<aside>",
    "💡 Move notes into one local folder first.",
    "</aside>",
    "",
    "<aside>",
    "⚠️ Check CSV databases separately.",
    "</aside>",
    "",
    "See [Roadmap](Roadmap%20a1b2c3d4e5f678901234567890abcdef.md) and [Q1 Notes](Work%2000112233445566778899aabbccddeeff/Q1%20Notes%2011223344556677889900aabbccddeeff.md).",
    "",
    "![Diagram](Weekly%20Plan%20a1b2c3d4e5f678901234567890abcdef/arch.png)",
    "",
    "```html",
    "<aside>Do not touch code fence</aside>",
    "```",
  ].join("\n");
  const res = cleaner.cleanNote(input, { flattenBullets: false, wikilinks: true });
  assert.ok(res.text.includes("> [!TIP]\n> Move notes into one local folder first."), res.text);
  assert.ok(res.text.includes("> [!WARNING]\n> Check CSV databases separately."), res.text);
  assert.ok(res.text.includes("See [[Roadmap]] and [[Q1 Notes]]."), res.text);
  assert.ok(res.text.includes("![Diagram](i/arch.png)"), res.text);
  assert.ok(res.text.includes("<aside>Do not touch code fence</aside>"), "code fence must stay intact");
  assert.equal(cleaner.cleanFileName("Weekly Plan a1b2c3d4e5f678901234567890abcdef.md"), "Weekly Plan.md");

  const stdLinks = cleaner.cleanNote(input, { flattenBullets: false, wikilinks: false });
  assert.ok(stdLinks.text.includes("[Roadmap](Roadmap.md)"), stdLinks.text);
  assert.ok(stdLinks.text.includes("[Q1 Notes](Work/Q1%20Notes.md)"), stdLinks.text);
}

// 3. Logseq properties & tasks + Obsidian embeds and block links
{
  const input = [
    "- TODO Ship release",
    "  id:: 65f0a1b2-3c4d-5e6f-7a8b-9c0d1e2f3a4b",
    "  collapsed:: true",
    "- DONE Write guide",
    "- See [[Project Plan#^blk123|plan]] and ![[shot.png|600]] and ![[Summary]]",
  ].join("\n");
  const res = cleaner.cleanNote(input, { flattenBullets: false, wikilinks: true });
  assert.ok(!res.text.includes("id::"), "Logseq id property removed");
  assert.ok(!res.text.includes("collapsed::"), "Logseq collapsed property removed");
  assert.ok(res.text.includes("- [ ] Ship release"), res.text);
  assert.ok(res.text.includes("- [x] Write guide"), res.text);
  assert.ok(res.text.includes("[[Project Plan|plan]]"), res.text);
  assert.ok(res.text.includes("![shot.png](i/shot.png)"), res.text);
  assert.ok(res.text.includes("[[Summary]]"), res.text);
}

// 4. ZIP round-trip + nested Notion ExportPart-1.zip unwrap + image relocation
{
  const innerZip = cleaner.writeZip([
    {
      name: "Work 00112233445566778899aabbccddeeff/Weekly Plan a1b2c3d4e5f678901234567890abcdef.md",
      data: "# Weekly Plan\n\n![Pic](Weekly%20Plan%20a1b2c3d4e5f678901234567890abcdef/pic.png)\n",
    },
    {
      name: "Work 00112233445566778899aabbccddeeff/Weekly Plan a1b2c3d4e5f678901234567890abcdef/pic.png",
      data: new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]),
    },
    {
      name: "Work 00112233445566778899aabbccddeeff/Tasks 11223344556677889900aabbccddeeff.csv",
      data: "Name,Status\nLaunch,Done\n",
    },
    {
      name: "__MACOSX/._ignore.md",
      data: "junk",
    },
  ]);
  const outerZip = cleaner.writeZip([{ name: "ExportPart-1.zip", data: innerZip }]);
  const cleaned = await cleaner.cleanArchive(outerZip, { flattenBullets: false, wikilinks: true });
  assert.equal(cleaned.summary.notes, 1);
  assert.equal(cleaned.summary.images, 1);
  assert.equal(cleaned.summary.csvs, 1);
  const names = cleaned.entries.map((e) => e.name).sort();
  assert.deepEqual(names, ["Work/Tasks.csv", "Work/Weekly Plan.md", "Work/i/pic.png"]);

  // Verify the written output ZIP parses cleanly back through readZip
  const roundTrip = await cleaner.readZip(cleaned.zipBytes);
  assert.equal(roundTrip.length, 3);
  const noteEntry = roundTrip.find((e) => e.name === "Work/Weekly Plan.md");
  assert.ok(new TextDecoder().decode(noteEntry.data).includes("![Pic](i/pic.png)"));
}

// 5. Deflate-compressed ZIP input check
{
  // Build a real deflate-compressed zip entry to verify method=8 path
  const raw = Buffer.from("- {{[[TODO]]}} Deflated Roam note", "utf-8");
  const comp = zlib.deflateRawSync(raw);
  const nameBuf = Buffer.from("January 5th, 2026.md", "utf-8");
  const crc = zlib.crc32(raw);

  const local = Buffer.alloc(30 + nameBuf.length);
  local.writeUInt32LE(0x04034b50, 0);
  local.writeUInt16LE(20, 4);
  local.writeUInt16LE(0x0800, 6);
  local.writeUInt16LE(8, 8); // DEFLATE
  local.writeUInt32LE(crc >>> 0, 14);
  local.writeUInt32LE(comp.length, 18);
  local.writeUInt32LE(raw.length, 22);
  local.writeUInt16LE(nameBuf.length, 26);
  nameBuf.copy(local, 30);

  const cdOffset = local.length + comp.length;
  const central = Buffer.alloc(46 + nameBuf.length);
  central.writeUInt32LE(0x02014b50, 0);
  central.writeUInt16LE(20, 4);
  central.writeUInt16LE(20, 6);
  central.writeUInt16LE(0x0800, 8);
  central.writeUInt16LE(8, 10);
  central.writeUInt32LE(crc >>> 0, 16);
  central.writeUInt32LE(comp.length, 20);
  central.writeUInt32LE(raw.length, 24);
  central.writeUInt16LE(nameBuf.length, 28);
  central.writeUInt32LE(0, 42);
  nameBuf.copy(central, 46);

  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(1, 8);
  eocd.writeUInt16LE(1, 10);
  eocd.writeUInt32LE(central.length, 12);
  eocd.writeUInt32LE(cdOffset, 16);

  const deflatedZip = Buffer.concat([local, comp, central, eocd]);
  const res = await cleaner.cleanArchive(deflatedZip, { flattenBullets: true, wikilinks: true });
  assert.equal(res.entries.length, 1);
  assert.equal(res.entries[0].name, "2026-01-05.md");
  assert.equal(new TextDecoder().decode(res.entries[0].data), "- [ ] Deflated Roam note");
}

console.log("notes-to-markdown-core: all 5 test suites passed.");
