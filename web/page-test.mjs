// Loads onedrive-backup.html in jsdom with fake folders and drives it like a person would:
// quick-add, drag several folders at once, OneDrive, a backup, history, schedule
// with several times and days, a second dashboard, Back Up All, bulk actions.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";
import { DirHandle } from "./fakefs.mjs";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "odbpage-"));
const home = path.join(root, "home");
const od = path.join(home, "Library/CloudStorage/OneDrive-TestOrg");
const mk = (rel, text) => { const f = path.join(home, rel); fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, text); };
fs.mkdirSync(od, { recursive: true });
mk("Movies/clip.mov", "movie bytes");
mk("Movies/<img src=x onerror=alert(1)>.txt", "x");
mk("Desktop/note.txt", "desk");
mk("Documents/report.txt", "docs");
mk("Music/song.mp3", "la");

const picks = [];
let failures = 0;
const expect = (c, what) => { if (!c) { failures++; console.log("FAIL  " + what); } else console.log("PASS  " + what); };

const dom = new JSDOM(fs.readFileSync(process.env.PAGE || "onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/onedrive-backup.html",
  beforeParse(w) {
    w.indexedDB = globalThis.indexedDB; w.IDBKeyRange = globalThis.IDBKeyRange; w.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w, "crypto", { value: globalThis.crypto });
    w.TransformStream = TransformStream; w.ReadableStream = ReadableStream; w.WritableStream = WritableStream;
    w.showDirectoryPicker = async opts => { w.lastPickerStart = opts?.startIn; return picks.shift(); };
    w.confirm = () => true;
    w.alert = () => { failures++; console.log("FAIL  alert() ran: markup was injected"); };
    w.onerror = m => { failures++; console.log("FAIL  page error: " + m); };
  },
});
const w = dom.window, d = w.document;
const wait = ms => new Promise(r => setTimeout(r, ms));
const $ = sel => d.querySelector(sel);
const click = sel => { const el = $(sel); if (!el) throw new Error("missing " + sel); el.click(); };
const change = (el, set) => { set(el); el.dispatchEvent(new w.Event("change", { bubbles: true })); };
const until = async (fn, ms = 5000) => { const t = Date.now(); while (!fn()) { if (Date.now() - t > ms) return false; await wait(25); } return true; };
const pageText = () => $("#page").textContent;
const tab = name => click(`#tabs [data-page="${name}"]`);

// ---- First visit: dashboard 1, Folders ----
expect(await until(() => $("#page").innerHTML.length > 0), "page renders");
expect($("#tabs [data-page='folders']")?.classList.contains("active"), "first visit opens the dashboard's Folders tab");

picks.push(new DirHandle(path.join(home, "Movies")));
click('[data-act="pick-source"][data-start="videos"]');
expect(await until(() => pageText().includes("clip") || $$folders().includes("Movies")), "Movies added with one click");
expect(w.lastPickerStart === "videos", "Movies button opens the picker at Movies");
function $$folders() { return [...d.querySelectorAll(".folder .strong")].map(e => e.textContent.trim()).join("|"); }

// Drag Desktop and Documents together.
const drop = new w.Event("drop", { bubbles: true, cancelable: true });
const handles = [new DirHandle(path.join(home, "Desktop")), new DirHandle(path.join(home, "Documents"))];
drop.dataTransfer = { items: handles.map(h => ({ kind: "file", getAsFileSystemHandle: async () => h })) };
$("#drop").dispatchEvent(drop);
expect(await until(() => $$folders().includes("Desktop") && $$folders().includes("Documents")), "two folders added in one drag");

picks.push(new DirHandle(od));
click('[data-act="pick-onedrive"]');
expect(await until(() => pageText().includes("OneDrive-TestOrg")), "OneDrive chosen");
change($("#f-mac"), el => { el.value = "Test: Mac"; });
expect(await until(() => $("#f-mac")?.value === "Test- Mac"), "Mac name made safe for OneDrive");

// ---- Back up dashboard 1 ----
tab("overview");
await until(() => $('[data-act="backup"]') && !$('[data-act="backup"]').disabled);
click('[data-act="backup"]');
expect(await until(() => /^Last backup/.test($("[data-headline]")?.textContent || "")), "backup finishes");
const B = rel => path.join(od, "Mac Backup/Test- Mac", rel);
expect(fs.readFileSync(B("Movies/clip.mov"), "utf8") === "movie bytes", "Movies copied");
expect(fs.readFileSync(B("Desktop/note.txt"), "utf8") === "desk" && fs.existsSync(B("Documents/report.txt")), "dragged folders copied");

tab("history");
await wait(50);
expect(pageText().includes("<img src=x onerror=alert(1)>.txt") && !$("#page img"), "hostile file name shown as text");

// ---- Schedule: two times, weekdays ----
tab("settings");
await wait(50);
change($("#f-sched"), el => { el.value = "daily"; });
await until(() => $('[data-act="time-add"]'));
click('[data-act="time-add"]');
await until(() => d.querySelectorAll('[data-field="schedule.time"]').length === 2);
change(d.querySelectorAll('[data-field="schedule.time"]')[1], el => { el.value = "18:30"; });
await wait(50);
click('[data-act="days"][data-set="weekdays"]');
await wait(80);
expect(/Weekdays at .*1:00.*6:30/i.test(pageText()), "schedule reads 'Weekdays at 1:00 PM, 6:30 PM': " + (pageText().match(/Weekdays at [^.]*/) || [""])[0]);
change($('[data-field="schedule.day"][value="6"]'), el => { el.checked = true; });
await wait(80);
expect(/Mon, Tue, Wed, Thu, Fri, Sat at/.test(pageText()), "Saturday added to the days");

// Arrow keys move between tabs.
const activeTab = () => $("#tabs .active")?.dataset.page;
$("#tabs .active").dispatchEvent(new w.KeyboardEvent("keydown", { key: "ArrowLeft", bubbles: true }));
await wait(50);
expect(activeTab() === "history" && d.activeElement === $("#tabs .active"), "← moves to the previous tab and focuses it");
$("#tabs .active").dispatchEvent(new w.KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true }));
await wait(50);
expect(activeTab() === "settings", "→ moves back");

// Editing a time to one already listed merges them and says so.
change(d.querySelectorAll('[data-field="schedule.time"]')[1], el => { el.value = "13:00"; });
await wait(80);
expect(/already in the list/.test($("#notice").textContent) && d.querySelectorAll('[data-field="schedule.time"]').length === 1, "duplicate time merged with a notice");

// ---- Second dashboard ----
click('[data-act="new-dash"]');
await until(() => $("#f-name"));
change($("#f-name"), el => { el.value = "Media"; });
await wait(50);
expect($("#page-title").textContent === "Media", "new dashboard renamed");
tab("folders");
await wait(50);
picks.push(new DirHandle(path.join(home, "Music")));
click('[data-act="pick-source"][data-start="music"]');
await until(() => $$folders().includes("Music"));
picks.push(new DirHandle(path.join(home, "Movies")));
click('[data-act="pick-source"][data-start="videos"]');
expect(await until(() => /already in the dashboard/.test($("#notice").textContent)), "same folder refused in a second dashboard");
expect(pageText().includes("OneDrive-TestOrg"), "new dashboard starts with the same OneDrive folder");

// ---- Home: both dashboards, Back Up All runs them one after the other ----
click('[data-act="home"]');
await wait(50);
expect(d.querySelectorAll(".dash-card").length === 2, "All Dashboards shows two cards");
fs.writeFileSync(path.join(home, "Desktop/new.txt"), "fresh");
click('[data-act="backup-all"]');
expect(await until(() => fs.existsSync(B("Music/song.mp3")) && fs.existsSync(B("Desktop/new.txt")), 8000), "Back Up All backed up both dashboards");
expect(await until(() => [...d.querySelectorAll("[data-headline]")].every(e => /^Last backup/.test(e.textContent))), "both cards show their last backup");

// ---- Bulk actions on dashboard 1 ----
click('.dash-link');
await wait(30);
tab("folders");
await wait(50);
change($('[data-act="select-all"]'), el => { el.checked = true; });
await until(() => $(".bulk"));
expect(/3 selected/.test($(".bulk").textContent), "select all ticks three folders");
click('[data-act="bulk"][data-op="off"]');
await wait(80);
expect([...d.querySelectorAll('[data-act="toggle"]')].every(x => !x.checked), "Turn Off switched all three off");
change(d.querySelector('[data-act="select"]'), el => { el.checked = true; });
await until(() => $('[data-act="bulk-move"]'));
change($('[data-act="bulk-move"]'), el => { el.value = el.options[1].value; });
await wait(80);
expect(d.querySelectorAll(".folder").length === 2, "one folder moved out of this dashboard");
expect(/Moved .* to "Media"/.test($("#notice").textContent), "move confirmed");

// Stored data: two dashboards, unique backup names.
const stored = await new Promise(res => {
  const r = indexedDB.open("onedrive-backup", 1);
  r.onsuccess = () => { const g = r.result.transaction("kv").objectStore("kv").get("app"); g.onsuccess = () => { r.result.close(); res(g.result); }; };
});
const names = stored.dashboards.flatMap(x => x.sources.map(s => s.backupName.toLowerCase()));
expect(stored.dashboards.length === 2 && new Set(names).size === names.length, "saved: two dashboards, no shared backup folder names");

// ---- Reopen after three hours: missed backups are reported ----
w.close();
await new Promise((res, rej) => {
  const r = indexedDB.open("onedrive-backup", 1);
  r.onsuccess = () => { const t = r.result.transaction("kv", "readwrite"); t.objectStore("kv").put(Date.now() - 3 * 3600e3, "alive"); t.oncomplete = () => { r.result.close(); res(); }; t.onerror = () => rej(t.error); };
});
const dom2 = new JSDOM(fs.readFileSync(process.env.PAGE || "onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/onedrive-backup.html",
  beforeParse(w2) {
    w2.indexedDB = globalThis.indexedDB; w2.IDBKeyRange = globalThis.IDBKeyRange; w2.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w2, "crypto", { value: globalThis.crypto });
    w2.TransformStream = TransformStream; w2.ReadableStream = ReadableStream; w2.WritableStream = WritableStream;
    w2.showDirectoryPicker = async () => null;
  },
});
const d2 = dom2.window.document;
expect(await until(() => /was not running from/.test(d2.querySelector("#notice")?.textContent || "")), "missed-backup gap is reported after reopening");
expect(d2.querySelectorAll(".dash-link").length === 2, "both dashboards come back after reopening");
dom2.window.close();

fs.rmSync(root, { recursive: true, force: true });
console.log(failures ? `${failures} FAILED` : "PAGE TEST PASS");
process.exit(failures ? 1 : 0);
