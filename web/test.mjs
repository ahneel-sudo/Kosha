// Tests the Kosha Web engine in Node against a fake File System Access API
// backed by real files in /tmp. Run: node test.mjs
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import os from "node:os";
import vm from "node:vm";

import { FakeWritable, FileHandle, DirHandle, err } from "./fakefs.mjs";

// ---- Load the engine ----
const code = fs.readFileSync(new URL("./engine.js", import.meta.url), "utf8");
const ctx = { crypto, TransformStream, ReadableStream, WritableStream, console, Date, Set, Map, JSON, Math, RegExp, Object, Array, String, Error, Promise };
vm.createContext(ctx);
vm.runInContext(code + "\nthis.Engine = Engine;", ctx);
const K = ctx.Engine;

// ---- Tiny runner ----
let failures = 0, passed = 0;
const expect = (cond, what) => { if (!cond) { failures++; console.log("   FAIL: " + what); } };
async function test(name, fn) {
  const before = failures;
  try { await fn(); } catch (e) { failures++; console.log(`   threw: ${e.stack}`); }
  if (failures === before) { passed++; console.log("PASS  " + name); } else console.log("FAIL  " + name);
}

function sandbox() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "odbweb-"));
  const home = path.join(root, "home");
  const od = path.join(home, "Library/CloudStorage/OneDrive-TestOrg");
  fs.mkdirSync(od, { recursive: true });
  const write = (rel, text, mtime) => {
    const f = path.join(home, rel);
    fs.mkdirSync(path.dirname(f), { recursive: true });
    fs.writeFileSync(f, text);
    if (mtime) fs.utimesSync(f, mtime, mtime);
  };
  const settings = (folders = ["Documents"], extra = {}) => {
    const sources = folders.map(f => {
      fs.mkdirSync(path.join(home, f), { recursive: true });
      return { id: f, name: f, backupName: f, enabled: true, handle: new DirHandle(path.join(home, f)) };
    });
    return { sources, oneDrive: new DirHandle(od), backupFolderName: "Mac Backup", computerName: "Test Mac",
             deletionPolicy: "keep", excludes: K.DEFAULT_EXCLUDES, skipHidden: false,
             installID: "11111111-2222-3333-4444-555555555555", ...extra };
  };
  const backup = rel => path.join(od, "Mac Backup/Test Mac", rel);
  return { root, home, od, write, settings, backup, cleanup: () => fs.rmSync(root, { recursive: true, force: true }) };
}
const run = (s, opts) => K.runBackup(s, opts);

await test("copies new files, then skips unchanged", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "hello");
  b.write("Documents/sub/b.txt", "world");
  const s = b.settings();
  const r1 = await run(s);
  expect(r1.outcome === "success", "first success " + r1.outcome + " " + r1.message);
  expect(r1.sources[0].copied === 2, "copied 2");
  expect(fs.readFileSync(b.backup("Documents/sub/b.txt"), "utf8") === "world", "content");
  const r2 = await run(s);
  expect(r2.sources[0].copied === 0 && r2.sources[0].unchanged === 2, `second: copied ${r2.sources[0].copied} unchanged ${r2.sources[0].unchanged}`);
  b.cleanup();
});

await test("copies a changed file", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "one", new Date(Date.now() - 3600e3));
  const s = b.settings();
  await run(s);
  await new Promise(r => setTimeout(r, 20));
  b.write("Documents/a.txt", "two!");   // mtime now: newer than the backup copy
  const r = await run(s);
  expect(r.sources[0].copied === 1, "recopied");
  expect(fs.readFileSync(b.backup("Documents/a.txt"), "utf8") === "two!", "new content");
  b.cleanup();
});

await test("same size, edited later, is copied", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "AAAA");
  const s = b.settings();
  await run(s);
  // Make the backup look older than a fresh edit of the same size.
  fs.utimesSync(b.backup("Documents/a.txt"), new Date(Date.now() - 7200e3), new Date(Date.now() - 7200e3));
  b.write("Documents/a.txt", "BBBB");
  const r = await run(s);
  expect(r.sources[0].copied === 1, "copied same-size edit");
  expect(fs.readFileSync(b.backup("Documents/a.txt"), "utf8") === "BBBB", "content BBBB");
  b.cleanup();
});

await test("skips excluded, bad names, and app bundles", async () => {
  const b = sandbox();
  b.write("Documents/.DS_Store", "x");
  b.write("Documents/keep.txt", "x");
  b.write("Documents/what?.txt", "x");
  b.write("Documents/cache.tmp", "x");
  b.write("Documents/Tool.app/Contents/Info.plist", "x");
  const r = await run(b.settings());
  expect(r.sources[0].copied === 1, "copied 1, got " + r.sources[0].copied);
  expect(r.sources[0].skipped === 2, "skipped 2, got " + r.sources[0].skipped);
  expect(r.outcome === "success", "success");
  expect(!fs.existsSync(b.backup("Documents/.DS_Store")), "no DS_Store");
  b.cleanup();
});

await test("keeps deleted files by default", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "x");
  const s = b.settings();
  await run(s);
  fs.rmSync(path.join(b.home, "Documents/a.txt"));
  const r = await run(s);
  expect(r.sources[0].deleted === 0 && fs.existsSync(b.backup("Documents/a.txt")), "kept");
  b.cleanup();
});

await test("mirror removes deleted files and lists them", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "x");
  b.write("Documents/old/b.txt", "x");
  const s = b.settings(["Documents"], { deletionPolicy: "mirror" });
  await run(s);
  fs.rmSync(path.join(b.home, "Documents/old"), { recursive: true });
  const r = await run(s);
  expect(r.sources[0].deleted === 1, "deleted 1");
  expect(r.removed[0] === "Documents/old/b.txt", "listed " + r.removed[0]);
  expect(!fs.existsSync(b.backup("Documents/old")), "empty folder removed");
  expect(fs.existsSync(b.backup("Documents/a.txt")), "a kept");
  expect(K.logText(r).includes("old/b.txt"), "in log");
  b.cleanup();
});

await test("mirror keeps a file renamed by case only", async () => {
  const b = sandbox();
  b.write("Documents/Report.txt", "x");
  const s = b.settings(["Documents"], { deletionPolicy: "mirror" });
  await run(s);
  // Simulate the case-insensitive Mac disk: the backup keeps the old case, the Mac has the new one.
  fs.renameSync(path.join(b.home, "Documents/Report.txt"), path.join(b.home, "Documents/report.txt"));
  const r = await run(s);
  expect(r.sources[0].deleted === 0, "nothing deleted, got " + r.sources[0].deleted);
  b.cleanup();
});

await test("mirror refuses mass deletion", async () => {
  const b = sandbox();
  for (let i = 0; i < 10; i++) b.write(`Documents/f${i}.txt`, "x");
  const s = b.settings(["Documents"], { deletionPolicy: "mirror" });
  await run(s);
  for (let i = 0; i < 9; i++) fs.rmSync(path.join(b.home, `Documents/f${i}.txt`));
  const r = await run(s, { guardMinimum: 5 });
  expect(r.sources[0].deleted === 0, "nothing deleted");
  expect(/looks wrong/.test(r.sources[0].note || ""), "note");
  b.cleanup();
});

await test("unreadable file blocks mirror deletion for that folder", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "x");
  b.write("Documents/b.txt", "x");
  const s = b.settings(["Documents"], { deletionPolicy: "mirror" });
  await run(s);
  // b.txt's details cannot be read this time.
  const real = s.sources[0].handle;
  s.sources[0].handle = {
    kind: "directory", name: "Documents",
    async *entries() {
      for await (const [n, h] of real.entries()) {
        if (n === "b.txt") yield [n, { kind: "file", name: n, getFile: async () => { throw err("NotReadableError"); } }];
        else yield [n, h];
      }
    },
  };
  const r = await run(s);
  expect(r.sources[0].deleted === 0, "no deletion");
  expect(fs.existsSync(b.backup("Documents/b.txt")), "b backup kept");
  expect(r.outcome === "partial", "partial, got " + r.outcome);
  b.cleanup();
});

await test("second install with the same Mac name is stopped; take over works", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "x");
  const s1 = b.settings();
  expect((await run(s1)).outcome === "success", "first ok");
  const s2 = { ...b.settings(["Documents"], { deletionPolicy: "mirror" }), installID: "99999999-2222-3333-4444-555555555555" };
  const r = await run(s2);
  expect(r.outcome === "failed" && r.otherOwner === "Test Mac", "blocked: " + r.message);
  expect(fs.existsSync(b.backup("Documents/a.txt")), "first Mac's file intact");
  await K.claimOwner(new DirHandle(b.backup("")), s2.installID, "Test Mac");
  expect((await run(s2)).outcome === "success", "after take over");
  b.cleanup();
});

await test("owner marker uses an ISO date without milliseconds and an upper-case UUID (readable by the Mac app version)", async () => {
  const b = sandbox();
  await run(b.settings());
  const m = JSON.parse(fs.readFileSync(b.backup(".onedrive-backup-owner"), "utf8"));
  expect(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/.test(m.claimed), "date " + m.claimed);
  expect(m.installID === "11111111-2222-3333-4444-555555555555".toUpperCase(), "id");
  expect(m.computerName === "Test Mac", "name");
  b.cleanup();
});

await test("reads an owner marker written by another install", async () => {
  const b = sandbox();
  fs.mkdirSync(b.backup(""), { recursive: true });
  fs.writeFileSync(b.backup(".onedrive-backup-owner"), JSON.stringify({ claimed: "2026-11-27T10:00:00Z", computerName: "Mac mini", installID: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE" }));
  const r = await run(b.settings());
  expect(r.otherOwner === "Mac mini", "other owner from app marker");
  b.cleanup();
});

await test("old marker name (.kosha-owner): another install is still detected, our own is renamed", async () => {
  const b = sandbox();
  fs.mkdirSync(b.backup(""), { recursive: true });
  fs.writeFileSync(b.backup(".kosha-owner"), JSON.stringify({ claimed: "2026-11-27T10:00:00Z", computerName: "Mac mini", installID: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE" }));
  expect((await run(b.settings())).otherOwner === "Mac mini", "the Mac app version's marker blocks this install");
  fs.writeFileSync(b.backup(".kosha-owner"), JSON.stringify({ claimed: "2026-11-27T10:00:00Z", computerName: "Test Mac", installID: "11111111-2222-3333-4444-555555555555" }));
  const r = await run(b.settings());
  expect(r.outcome === "success", "our own old marker is accepted");
  expect(fs.existsSync(b.backup(".onedrive-backup-owner")), "the new marker name is written");
  b.cleanup();
});

await test("refuses a shared SharePoint library", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "x");
  const shared = path.join(b.home, "Library/CloudStorage/OneDrive-SharedLibraries-TestOrg");
  fs.mkdirSync(shared, { recursive: true });
  const r = await run({ ...b.settings(), oneDrive: new DirHandle(shared) });
  expect(r.outcome === "failed" && /shared SharePoint/.test(r.message), "refused");
  b.cleanup();
});

await test("stops cleanly when the OneDrive folder is gone, without recreating it", async () => {
  const b = sandbox();
  b.write("Documents/a.txt", "x");
  const s = b.settings();
  fs.rmSync(b.od, { recursive: true });
  const r = await run(s);
  expect(r.outcome === "failed", "failed");
  expect(!fs.existsSync(b.od), "OneDrive folder not recreated");
  b.cleanup();
});

await test("stop leaves no half-written file", async () => {
  const b = sandbox();
  b.write("Documents/big.bin", "x".repeat(5_000_000));
  const ac = new AbortController();
  const r = await run(b.settings(), { signal: ac.signal, onProgress: p => { if (p.phase === "copying" && p.bytesCopied > 0) ac.abort(); } });
  expect(r.outcome === "cancelled", "cancelled, got " + r.outcome);
  // A file new in this run must not be left behind at all, not even empty.
  expect(!fs.existsSync(b.backup("Documents/big.bin")), "no leftover file (empty or partial)");
  expect(!fs.existsSync(b.backup("Documents/big.bin.crswap")), "no swap left");
  b.cleanup();
});

await test("stop keeps an existing backup copy intact", async () => {
  const b = sandbox();
  b.write("Documents/big.bin", "a".repeat(3_000_000), new Date(Date.now() - 3600e3));
  const s = b.settings();
  await run(s);
  b.write("Documents/big.bin", "b".repeat(5_000_000)); // changed: will be recopied
  const ac = new AbortController();
  const r = await run(s, { signal: ac.signal, onProgress: p => { if (p.phase === "copying" && p.bytesCopied > 0) ac.abort(); } });
  expect(r.outcome === "cancelled", "cancelled");
  const kept = fs.readFileSync(b.backup("Documents/big.bin"), "utf8");
  expect(kept.length === 3_000_000 && kept[0] === "a", "old copy untouched, length " + kept.length);
  b.cleanup();
});

await test("a failed copy of a new file leaves nothing behind", async () => {
  const b = sandbox();
  b.write("Documents/ok.txt", "fine");
  b.write("Documents/bad.txt", "will fail mid-copy");
  const s = b.settings();
  const real = s.sources[0].handle;
  s.sources[0].handle = {
    kind: "directory", name: "Documents",
    async *entries() {
      for await (const [n, h] of real.entries()) {
        if (n !== "bad.txt") { yield [n, h]; continue; }
        const f = await h.getFile();
        yield [n, { kind: "file", name: n, getFile: async () => ({ ...f,
          stream: () => new ReadableStream({ start(c) { c.enqueue(new Uint8Array([1, 2, 3])); c.error(err("NotReadableError")); } }) }) }];
      }
    },
  };
  const r = await run(s);
  expect(r.sources[0].copied === 1 && r.sources[0].failed === 1, `copied ${r.sources[0].copied} failed ${r.sources[0].failed}`);
  expect(!fs.existsSync(b.backup("Documents/bad.txt")), "no empty or partial bad.txt in the backup");
  expect(fs.existsSync(b.backup("Documents/ok.txt")), "ok.txt copied");
  b.cleanup();
});

await test("OneDrive folder vanishing mid-run stops once, without recreating it", async () => {
  const b = sandbox();
  for (let i = 0; i < 20; i++) b.write(`Documents/sub${i}/f.txt`, "x".repeat(1000));
  let removed = false;
  const r = await run(b.settings(), { onProgress: p => {
    if (!removed && p.phase === "copying" && p.filesCopied >= 2) { fs.rmSync(b.od, { recursive: true, force: true }); removed = true; }
  } });
  expect(removed, "folder removed during the run");
  expect(r.outcome === "failed" && /disappeared during the backup/.test(r.message || ""), "one clear message: " + r.message);
  expect(r.issueCount <= 1, "not a problem per remaining file, got " + r.issueCount);
  expect(!fs.existsSync(b.od), "OneDrive folder not recreated");
  b.cleanup();
});

await test("names, paths, exclusions, schedule", async () => {
  expect(K.nameProblem("report.pdf") === null, "ok name");
  expect(K.nameProblem("a:b") && K.nameProblem("CON") && K.nameProblem("~$x.docx") && K.nameProblem(" lead"), "bad names");
  expect(K.pathProblem("a/".repeat(201), 1), "long path");
  expect(K.safeName("My Mac: Pro", "x") === "Ahneel's Mac- Pro", "safeName");
  expect(K.safeName("  ", "My Mac") === "My Mac", "fallback");
  const ex = K.makeExcluder(["*.tmp", ".DS_Store", "node_modules", "Icon\\r"], false);
  expect(ex("A.TMP") && ex(".DS_Store") && ex("node_modules") && ex("Icon\r") && !ex("notes.txt") && !ex(".zshrc"), "excluder");
  expect(K.makeExcluder([], true)(".zshrc"), "hidden");
  expect(K.makeExcluder(["  *.tmp  "], false)("a.tmp"), "patterns are trimmed");
  const neg = K.makeExcluder(["draft[!0-9].txt"], false);
  expect(neg("drafta.txt") && !neg("draft1.txt"), "[!...] means none of these");
  expect(K.isOneDriveFolderName("OneDrive") && K.isOneDriveFolderName("OneDrive-YourOrg") && K.isOneDriveFolderName("OneDrive - YourOrg"), "OneDrive names");
  expect(!K.isOneDriveFolderName("OneDrive notes") && !K.isOneDriveFolderName("OneDriveBackup"), "not OneDrive names");
  expect(K.matchKey("Report.PDF") === K.matchKey("report.pdf"), "matchKey case");
  expect(K.matchKey("e\u0301") === K.matchKey("\u00e9"), "matchKey unicode form");
  const last = new Date(2026, 10, 27, 13, 5);
  const daily = { kind: "daily", hour: 13, minute: 0 };
  expect(K.nextRun(daily, last).getTime() === new Date(2026, 10, 28, 13, 0).getTime(), "daily next");
  expect(!K.isDue(daily, last, new Date(2026, 10, 28, 12, 59)), "not yet due");
  expect(K.isDue(daily, last, new Date(2026, 10, 29, 9, 0)), "missed while asleep is due");
  expect(K.isDue({ kind: "hourly" }, null), "first due");
  expect(!K.isDue({ kind: "manual" }, null), "manual never");
});

await test("stored settings are checked, not trusted", async () => {
  const d = { sources: [], oneDrive: null, backupFolderName: "Mac Backup", computerName: "My Mac", deletionPolicy: "keep",
              excludes: ["*.tmp"], skipHidden: false, schedule: { kind: "daily", hour: 13, minute: 0 }, keepAwake: true,
              installID: "11111111-2222-3333-4444-555555555555", rememberFolders: true, keepFileNames: true };
  const c = K.cleanSettings({
    sources: [{ id: 'x" onmouseover="1', name: "A" }, { id: "ok-1", name: "Docs", backupName: "Docs:/", handle: { kind: "file" } }, "junk"],
    oneDrive: { kind: "directory" }, // not a real handle
    backupFolderName: "<b>", computerName: 42, deletionPolicy: "everything",
    excludes: "*.tmp", schedule: { kind: "never", hour: '1"><b>', minute: 99 }, installID: "nope", keepAwake: "yes",
  }, d);
  expect(c.sources.length === 1 && c.sources[0].id === "ok-1", "bad source ids dropped");
  expect(c.sources[0].handle === null, "non-folder handle dropped");
  expect(c.sources[0].backupName === "Docs--", "backup name made safe: " + c.sources[0].backupName);
  expect(c.oneDrive === null, "fake OneDrive handle dropped");
  expect(c.backupFolderName === "-b-" && c.computerName === "My Mac", "names cleaned: " + c.backupFolderName);
  expect(c.deletionPolicy === "keep", "unknown deletion policy falls back to keep");
  expect(c.schedule.kind === "daily" && c.schedule.hour === 13 && c.schedule.minute === 0, "schedule reset");
  expect(c.installID === d.installID && c.keepAwake === true && Array.isArray(c.excludes), "other fields reset");
  expect(K.cleanSettings(null, d) === d && K.cleanSettings("garbage", d) === d, "garbage gives defaults");
});

await test("stored history is checked, not trusted", async () => {
  const good = { id: "abc-1", started: "2026-11-27T10:00:00Z", finished: "2026-11-27T10:05:00Z", outcome: "success",
                 sources: [{ name: "Docs", copied: "5", failed: -1, note: 7 }], issues: [{ kind: "evil", path: "p" }, { kind: "failed", path: "a/b", reason: "x" }],
                 issueCount: 2, removed: ["a", 5] };
  const h = K.cleanHistory([good, { ...good, id: "abc-2", outcome: 'success" x="1' }, { ...good, id: "abc-3", started: "never" }, null, 5]);
  expect(h.length === 1, "only the valid run kept, got " + h.length);
  expect(h[0].sources[0].copied === 0 && h[0].sources[0].failed === 0 && h[0].sources[0].note === null, "numbers and notes coerced");
  expect(h[0].issues.length === 1 && h[0].issues[0].kind === "failed", "unknown issue kinds dropped");
  expect(h[0].removed.length === 1, "non-string removed entries dropped");
  expect(K.cleanHistory("x").length === 0, "garbage gives empty history");
});

await test("file names can be left out of history", async () => {
  const r = { id: "a", started: "2026-11-27T10:00:00Z", finished: "2026-11-27T10:00:01Z", outcome: "partial", sources: [],
              issues: [{ kind: "failed", path: "Documents/Taxes/2025.pdf", reason: "permission denied" }], issueCount: 1, removed: ["Documents/x"] };
  const h = K.withoutFileNames(r);
  expect(h.issues[0].path === "Documents/…" && h.issues[0].reason === "permission denied", "path trimmed to top folder");
  expect(h.removed.length === 0 && h.namesHidden === true, "removed names dropped");
  expect(K.cleanReport(h).namesHidden === true, "flag survives storage");
});

await test("schedule: several times a day, chosen days", async () => {
  const sch = { kind: "daily", times: [{ hour: 18, minute: 30 }, { hour: 9, minute: 0 }], days: [1, 2, 3, 4, 5] }; // weekdays 09:00 and 18:30
  const thu0905 = new Date(2026, 10, 26, 9, 5);   // Thursday
  expect(K.nextRun(sch, thu0905).getTime() === new Date(2026, 10, 26, 18, 30).getTime(), "same day, next time");
  const fri1900 = new Date(2026, 10, 27, 19, 0);  // Friday evening
  expect(K.nextRun(sch, fri1900).getTime() === new Date(2026, 10, 30, 9, 0).getTime(), "skips the weekend to Monday 09:00");
  expect(!K.isDue(sch, fri1900, new Date(2026, 10, 29, 23, 0)), "not due on Sunday");
  expect(K.isDue(sch, fri1900, new Date(2026, 10, 30, 9, 1)), "due Monday morning");
  expect(K.nextRun({ kind: "daily", hour: 13, minute: 0 }, new Date(2026, 10, 27, 13, 5)).getTime() === new Date(2026, 10, 28, 13, 0).getTime(), "old single-time plans still work");
  const c = K.cleanSchedule({ kind: "daily", times: [{ hour: 9, minute: 0 }, { hour: 9, minute: 0 }, { hour: 25, minute: 0 }, "x"], days: [8, 1, 1] }, K.DEFAULT_SCHEDULE);
  expect(c.times.length === 1 && c.days.join() === "1", "duplicates and bad values dropped");
  expect(K.cleanSchedule({ kind: "daily", days: [] }, K.DEFAULT_SCHEDULE).days.length === 7, "no days means every day");
});

await test("dashboards: old saved data becomes dashboard 1; folder names stay unique across dashboards", async () => {
  const legacy = { sources: [{ id: "s1", name: "Movies", backupName: "Movies", enabled: true }], backupFolderName: "Mac Backup",
                   computerName: "GDLT564", schedule: { kind: "daily", hour: 9, minute: 30 }, installID: "11111111-2222-3333-4444-555555555555", keepFileNames: false };
  const a = K.cleanApp(legacy, "99999999-2222-3333-4444-555555555555");
  expect(a.dashboards.length === 1 && a.dashboards[0].name === "My backup", "legacy becomes one dashboard");
  expect(a.dashboards[0].sources[0].name === "Movies" && a.dashboards[0].computerName === "GDLT564", "folders and names kept");
  expect(a.dashboards[0].schedule.times[0].hour === 9 && a.dashboards[0].schedule.times[0].minute === 30, "time kept");
  expect(a.installID === legacy.installID && a.general.keepFileNames === false, "install ID and privacy choice kept");
  const two = K.cleanApp({ dashboards: [
    { id: "d1", name: "Work", sources: [{ id: "a", name: "Docs", backupName: "Docs" }] },
    { id: "d1", name: "Media", sources: [{ id: "a", name: "Docs2", backupName: "Docs" }, { id: "b", name: "Docs", backupName: "docs" }] },
  ] }, "99999999-2222-3333-4444-555555555555");
  expect(two.dashboards[0].id !== two.dashboards[1].id, "duplicate dashboard ids fixed");
  expect(two.dashboards[1].sources.length === 1, "duplicate folder id dropped");
  expect(two.dashboards[1].sources[0].backupName === "docs 2", "backup name made unique across dashboards: " + two.dashboards[1].sources[0].backupName);
  const h = K.cleanHistoryMap([{ id: "r1", started: "2026-11-27T10:00:00Z", finished: "2026-11-27T10:01:00Z", outcome: "success", sources: [], issues: [] }], ["x", "y"], "x");
  expect(h.x.length === 1 && h.y.length === 0, "old flat history goes to dashboard 1");
  expect(K.cleanApp(null, "99999999-2222-3333-4444-555555555555").dashboards.length === 1, "empty store gets one dashboard");
});

await test("Mac or Windows: detected, kept, and checked", async () => {
  expect(K.detectOS({ platform: "Win32" }) === "windows" && K.detectOS({ userAgentData: { platform: "Windows" } }) === "windows", "Windows detected");
  expect(K.detectOS({ platform: "MacIntel" }) === "mac" && K.detectOS(undefined) === "mac", "Mac detected (and the default)");
  const id = "99999999-2222-3333-4444-555555555555";
  expect(K.cleanApp(null, id, "windows").general.os === "windows", "new store takes the detected system");
  expect(K.cleanApp({ dashboards: [], general: { os: "mac" } }, id, "windows").general.os === "mac", "a saved choice wins over detection");
  expect(K.cleanApp({ dashboards: [], general: { os: "linux" } }, id, "windows").general.os === "windows", "unknown values fall back to detection");
  const ex = K.makeExcluder(K.DEFAULT_EXCLUDES, false);
  expect(ex("Thumbs.db") && ex("desktop.ini") && ex("$RECYCLE.BIN"), "Windows housekeeping files left out by default");
});

await test("scheduler: only dashboards with real work, and selected-folder runs don't count", async () => {
  const at = (h, m = 0, day = 27) => new Date(2026, 10, day, h, m).toISOString();
  const ok = (finished, extra = {}) => ({ id: "r" + Math.random(), started: finished, finished, outcome: "success", sources: [], issues: [], ...extra });
  const daily = { kind: "daily", times: [{ hour: 13, minute: 0 }], days: [0, 1, 2, 3, 4, 5, 6] };
  const od = { kind: "directory" };
  const dash = (id, sources, oneDrive = od) => ({ id, schedule: daily, oneDrive, sources });
  const on = [{ id: "s", enabled: true }], off = [{ id: "s", enabled: false }];
  const hist = {
    full: [ok(at(13, 5, 26))],                                      // yesterday's 13:05 full backup
    alloff: [ok(at(13, 5, 26))],
    noOD: [ok(at(13, 5, 26))],
    selected: [ok(at(15, 0), { selection: true }), ok(at(13, 5, 26))], // today 15:00 selected-only, after a missed 13:00
    failed: [{ ...ok(at(15, 30)), outcome: "failed" }, ok(at(13, 5, 26))],
    never: [],
  };
  const now = new Date(2026, 10, 27, 15, 50);
  const due = K.dueDashboards([
    dash("full", on), dash("alloff", off), dash("noOD", on, null), dash("selected", on), dash("failed", on), dash("never", on),
  ], id => hist[id], now);
  expect(due.includes("full"), "a normal dashboard is due after its time");
  expect(!due.includes("alloff"), "all folders off: not started (no hourly failures)");
  expect(!due.includes("noOD"), "no OneDrive folder: not started");
  expect(due.includes("selected"), "a selected-folders run doesn't cancel the missed full backup");
  expect(!due.includes("failed"), "waits an hour after a failure");
  expect(!due.includes("never"), "no history and no start point: not started");
  expect(!K.dueDashboards([dash("full", on)], id => hist[id], now, () => true).length, "busy dashboards are skipped");
  expect(K.lastFullBackup(hist.selected).finished === at(13, 5, 26), "lastFullBackup skips selection runs");
});

await test("schedule counts from when it was set: no manual first backup needed", async () => {
  const od = { kind: "directory" };
  const set = new Date(2026, 11, 4, 10, 0).toISOString();             // schedule saved at 10:00
  const d = { id: "x", oneDrive: od, sources: [{ id: "s", enabled: true }],
              schedule: { kind: "daily", times: [{ hour: 13, minute: 0 }], days: [0, 1, 2, 3, 4, 5, 6], since: set } };
  expect(!K.dueDashboards([d], () => [], new Date(2026, 11, 4, 12, 59)).length, "not due before 13:00");
  expect(K.dueDashboards([d], () => [], new Date(2026, 11, 4, 13, 0, 30)).length === 1, "due at 13:00 with no backup ever made");
  const late = { ...d, schedule: { ...d.schedule, since: new Date(2026, 11, 4, 14, 0).toISOString() } };
  expect(!K.dueDashboards([late], () => [], new Date(2026, 11, 4, 14, 1)).length, "set at 14:00 for 13:00: waits for tomorrow, no instant run");
  const noSince = { ...d, schedule: { ...d.schedule, since: null } };
  expect(!K.dueDashboards([noSince], () => [], new Date(2026, 11, 4, 13, 1)).length, "no start point and no history: nothing guessed");
  const ran = [{ id: "r", started: new Date(2026, 11, 4, 13, 0).toISOString(), finished: new Date(2026, 11, 4, 13, 2).toISOString(), outcome: "success", sources: [], issues: [] }];
  expect(!K.dueDashboards([d], () => ran, new Date(2026, 11, 4, 18, 0)).length, "after today's 13:00 backup, not due again today");
  expect(K.cleanSchedule({ kind: "daily", since: "garbage" }, K.DEFAULT_SCHEDULE).since === null, "bad start point dropped");
});

await test("schedule status says why it will or won't run", async () => {
  const od = { kind: "directory" };
  const since = new Date(2026, 11, 4, 10, 0).toISOString();
  const base = { id: "x", oneDrive: od, sources: [{ id: "s", enabled: true }], schedule: { kind: "daily", times: [{ hour: 13, minute: 0 }], days: [0, 1, 2, 3, 4, 5, 6], since } };
  const at = new Date(2026, 11, 4, 11, 0);
  expect(K.scheduleStatus({ ...base, schedule: { ...base.schedule, kind: "manual" } }, [], at).state === "off", "manual");
  expect(K.scheduleStatus({ ...base, oneDrive: null }, [], at).text.includes("OneDrive folder"), "no OneDrive");
  expect(K.scheduleStatus({ ...base, sources: [{ id: "s", enabled: false }] }, [], at).text.includes("switched off"), "all off");
  expect(K.scheduleStatus(base, [], at, { needsAccess: true }).state === "access", "needs Allow Access");
  const ok = K.scheduleStatus(base, [], at);
  expect(ok.state === "ok" && ok.next.getHours() === 13, "next at 13:00");
  expect(K.scheduleStatus(base, [], new Date(2026, 11, 4, 13, 1)).state === "due", "due");
  const failed = [{ id: "f", started: at.toISOString(), finished: at.toISOString(), outcome: "failed", sources: [], issues: [] }];
  expect(K.scheduleStatus(base, failed, new Date(2026, 11, 4, 11, 30)).state === "waiting", "waiting after a failure");
});

await test("Add a time never repeats a time already listed", async () => {
  expect(JSON.stringify(K.nextFreeTime([{ hour: 13, minute: 0 }])) === JSON.stringify({ hour: 17, minute: 0 }), "13:00 → 17:00");
  const t = K.nextFreeTime([{ hour: 1, minute: 0 }, { hour: 21, minute: 0 }]);
  expect(t && !(t.hour === 1 && t.minute === 0) && !(t.hour === 21), "with 01:00 and 21:00 it picks a free hour, got " + JSON.stringify(t));
});

await test("Windows hint for long paths; no Mac-app mention when asked not to", async () => {
  const b = sandbox();
  const longRel = "Documents/" + "deep-folder-name/".repeat(9) + "file.txt";
  b.write(longRel, "x");
  const s = b.settings(["Documents"], { longPathHint: true });
  const real = s.sources[0].handle;
  const failing = dir => ({
    kind: "directory", name: dir.name,
    async *entries() {
      for await (const [n, h] of dir.entries()) {
        if (h.kind === "directory") { yield [n, failing(h)]; continue; }
        const f = await h.getFile();
        yield [n, { kind: "file", name: n, getFile: async () => ({ ...f, stream: () => new ReadableStream({ start(c) { c.error(err("NotFoundError")); } }) }) }];
      }
    },
  });
  s.sources[0].handle = failing(real);
  const r = await run(s);
  expect(r.issues.some(i => /about 260 characters/.test(i.reason)), "long-path hint added on Windows");
  const s2 = b.settings();
  await run(s2);
  const r2 = await run({ ...b.settings(["Documents"], { macAppHint: false }), installID: "99999999-2222-3333-4444-555555555555" });
  expect(r2.otherOwner && !/Mac app/.test(r2.message), "owner message without the Mac app on Windows");
  b.cleanup();
});

await test("restore copies into a new folder", async () => {
  const b = sandbox();
  b.write("Documents/x/y.txt", "data");
  await run(b.settings());
  const target = path.join(b.root, "restore");
  fs.mkdirSync(target);
  const dst = new DirHandle(target);
  const name = await K.freeName(dst, "Documents");
  const res = await K.copyTree(new DirHandle(b.backup("Documents")), await dst.getDirectoryHandle(name, { create: true }));
  expect(res.copied === 1 && res.failed.length === 0, "copied");
  expect(fs.readFileSync(path.join(target, "Documents/x/y.txt"), "utf8") === "data", "content");
  expect(await K.freeName(dst, "Documents") === "Documents 2", "free name");
  b.cleanup();
});

console.log(failures === 0 ? `ALL PASS (${passed})` : `${failures} FAILED`);
process.exit(failures ? 1 : 0);
