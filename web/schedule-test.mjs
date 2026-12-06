// The scheduler in the real page, with a clock the test can move forward:
// set "daily at <a minute from now>", never press Back Up Now, move the clock past it,
// and the backup must run by itself. Also: what the page says when it can't run.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";
import { DirHandle } from "./fakefs.mjs";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "odbsched-"));
const home = path.join(root, "home");
const od = path.join(home, "Library/CloudStorage/OneDrive-TestOrg");
fs.mkdirSync(od, { recursive: true });
fs.mkdirSync(path.join(home, "Movies"), { recursive: true });
fs.writeFileSync(path.join(home, "Movies/clip.mov"), "scheduled bytes");

const picks = [new DirHandle(path.join(home, "Movies")), new DirHandle(od)];
let failures = 0;
const expect = (c, what) => { if (!c) { failures++; console.log("FAIL  " + what); } else console.log("PASS  " + what); };
let shift = 0; // milliseconds the page's clock runs ahead of the real one
const dom = new JSDOM(fs.readFileSync(process.env.PAGE || "onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/onedrive-backup.html",
  beforeParse(w) {
    const Real = Date;
    class ShiftedDate extends Real {
      constructor(...a) { if (a.length) super(...a); else super(Real.now() + shift); }
      static now() { return Real.now() + shift; }
    }
    w.Date = ShiftedDate;
    w.indexedDB = globalThis.indexedDB; w.IDBKeyRange = globalThis.IDBKeyRange; w.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w, "crypto", { value: globalThis.crypto });
    w.TransformStream = TransformStream; w.ReadableStream = ReadableStream; w.WritableStream = WritableStream;
    w.showDirectoryPicker = async () => picks.shift();
    w.confirm = () => true;
    w.onerror = m => { failures++; console.log("FAIL  page error: " + m); };
  },
});
const w = dom.window, d = w.document;
const wait = ms => new Promise(r => setTimeout(r, ms));
const $ = s => d.querySelector(s);
const until = async (fn, ms = 5000) => { const t = Date.now(); while (!fn()) { if (Date.now() - t > ms) return false; await wait(25); } return true; };
const change = (el, set) => { set(el); el.dispatchEvent(new w.Event("change", { bubbles: true })); };
const check = () => d.dispatchEvent(new w.Event("visibilitychange")); // runs the scheduled check now instead of waiting a minute
const status = () => $(".sched")?.textContent || "";

await until(() => $("#page").innerHTML);
$('[data-act="pick-source"][data-start="videos"]').click();
await until(() => d.querySelectorAll(".folder").length === 1);
$('#tabs [data-page="settings"]').click(); await wait(50);
expect(/choose the OneDrive folder/.test(status()), "status: paused until the OneDrive folder is chosen");
$('#tabs [data-page="folders"]').click(); await wait(30);
$('[data-act="pick-onedrive"]').click();
await until(() => $("#page").textContent.includes("OneDrive-TestOrg"));

// Daily at two minutes from now (page time).
const t = new Date(Date.now() + 2 * 60e3);
const hhmm = `${String(t.getHours()).padStart(2, "0")}:${String(t.getMinutes()).padStart(2, "0")}`;
$('#tabs [data-page="settings"]').click(); await wait(50);
change($("#f-sched"), el => { el.value = "daily"; }); await wait(50);
change($('[data-field="schedule.time"]'), el => { el.value = hhmm; }); await wait(50);
expect(/Next: today at/i.test($("#page").textContent), "Settings shows the next run today");

$('#tabs [data-page="overview"]').click(); await wait(50);
check(); await wait(300);
expect(!fs.existsSync(path.join(od, "Mac Backup/My Mac/Movies/clip.mov")), "nothing runs before the scheduled time");

// Three minutes later: the backup must start by itself.
shift = 3 * 60e3;
check();
const ran = await until(() => fs.existsSync(path.join(od, "Mac Backup/My Mac/Movies/clip.mov")), 6000);
expect(ran, "scheduled backup ran with no Back Up Now ever pressed");
expect(await until(() => /^Last backup/.test($("[data-headline]")?.textContent || "")), "Overview shows it as the last backup");
$('#tabs [data-page="history"]').click(); await wait(50);
expect(/scheduled/.test($("#page").textContent), "History marks it as a scheduled run");

// Same day, an hour later: no second run.
shift = 63 * 60e3;
fs.writeFileSync(path.join(home, "Movies/later.mov"), "x");
check(); await wait(400);
expect(!fs.existsSync(path.join(od, "Mac Backup/My Mac/Movies/later.mov")), "not run again later the same day");

// Every folder off: the schedule says it's paused and records no failures.
$('#tabs [data-page="folders"]').click(); await wait(40);
change($('[data-act="toggle"]'), el => { el.checked = false; }); await wait(60);
shift = 25 * 3600e3;
check(); await wait(400);
$('#tabs [data-page="overview"]').click(); await wait(40);
expect(/every folder is switched off/.test(status()), "status: paused because every folder is off");
$('#tabs [data-page="history"]').click(); await wait(40);
expect(d.querySelectorAll(".run").length === 1, "no failed runs recorded while paused");

w.close();
fs.rmSync(root, { recursive: true, force: true });
console.log(failures ? `${failures} FAILED` : "SCHEDULE TEST PASS");
process.exit(failures ? 1 : 0);
