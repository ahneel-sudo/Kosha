// The page in a Windows browser: Windows wording and defaults, switching to Mac and back, a backup.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";
import { DirHandle } from "./fakefs.mjs";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "odbwin-"));
const user = path.join(root, "Users", "anil");
const od = path.join(user, "OneDrive - TestOrg");
fs.mkdirSync(od, { recursive: true });
fs.mkdirSync(path.join(user, "Videos"), { recursive: true });
fs.writeFileSync(path.join(user, "Videos", "trip.mp4"), "video");
fs.writeFileSync(path.join(user, "Videos", "Thumbs.db"), "cache");
fs.writeFileSync(path.join(user, "Videos", "desktop.ini"), "[.ShellClassInfo]");

const picks = [];
let failures = 0;
const expect = (c, what) => { if (!c) { failures++; console.log("FAIL  " + what); } else console.log("PASS  " + what); };
const dom = new JSDOM(fs.readFileSync(process.env.PAGE || "onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///C:/Users/testuser/onedrive-backup.html",
  beforeParse(w) {
    Object.defineProperty(w.navigator, "platform", { value: "Win32" });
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
const text = () => $("#page").textContent + $("#notice").textContent;
const until = async (fn, ms = 4000) => { const t = Date.now(); while (!fn()) { if (Date.now() - t > ms) return false; await wait(25); } return true; };
const chooseOS = async v => { const el = $(`[data-field="os"][value="${v}"]`); el.checked = true; el.dispatchEvent(new w.Event("change", { bubbles: true })); await wait(80); };

await until(() => $("#page").innerHTML);
expect($('[data-field="os"][value="windows"]')?.checked, "Windows detected and chosen on first run");
expect(/This PC's folder/.test(text()) && /File Explorer/.test(text()) && /Ctrl-click/.test(text()), "Windows wording (PC, File Explorer, Ctrl-click)");
expect($('[data-act="pick-source"][data-start="videos"]').textContent === "Videos", "quick button says Videos");
expect($("#f-folder").value === "PC Backup" && $("#f-mac").value === "My PC", "Windows default folder names");
expect(/Back up important PC folders/.test(text()), "warns about OneDrive's own PC folder backup");
expect(/for Windows$/.test($("#brand-sub").textContent), "sidebar says for Windows");

await chooseOS("mac");
expect(/This Mac's folder/.test(text()) && /Finder/.test(text()), "switched to Mac wording");
expect($("#f-folder").value === "Mac Backup" && $("#f-mac").value === "My Mac", "untouched names follow to Mac defaults");
expect($('[data-act="pick-source"][data-start="videos"]').textContent === "Movies", "quick button says Movies on Mac");
await chooseOS("windows");
expect($("#f-folder").value === "PC Backup", "and back to Windows defaults");

// A custom name is never overwritten by switching.
const mac = $("#f-mac"); mac.value = "DESKTOP-4K2Q7"; mac.dispatchEvent(new w.Event("change", { bubbles: true }));
await wait(60);
await chooseOS("mac"); await chooseOS("windows");
expect($("#f-mac").value === "DESKTOP-4K2Q7", "a name you typed is kept when switching");

// Back up on "Windows".
picks.push(new DirHandle(path.join(user, "Videos")));
$('[data-act="pick-source"][data-start="videos"]').click();
await until(() => /Videos/.test([...d.querySelectorAll(".folder .strong")].map(e => e.textContent).join()));
picks.push(new DirHandle(od));
$('[data-act="pick-onedrive"]').click();
await until(() => text().includes("OneDrive - TestOrg"));
$('#tabs [data-page="overview"]').click();
await until(() => $('[data-act="backup"]') && !$('[data-act="backup"]').disabled);
$('[data-act="backup"]').click();
await until(() => /^Last backup/.test($("[data-headline]")?.textContent || ""));
const dest = path.join(od, "PC Backup", "DESKTOP-4K2Q7", "Videos");
expect(fs.readFileSync(path.join(dest, "trip.mp4"), "utf8") === "video", "copied into OneDrive - TestOrg › PC Backup › DESKTOP-4K2Q7 › Videos");
expect(!fs.existsSync(path.join(dest, "Thumbs.db")) && !fs.existsSync(path.join(dest, "desktop.ini")), "Thumbs.db and desktop.ini left out");
$('#tabs [data-page="history"]').click();
await wait(50);
expect(!/desktop\.ini/.test($("#page").textContent), "no 'reserved name' noise in History for desktop.ini");

// After a backup, switching system must not move it: names stay, and the notice says why.
$('[data-act="general"]').click();
await wait(50);
await chooseOS("mac");
$('.dash-link').click(); await wait(30); $('#tabs [data-page="folders"]').click(); await wait(50);
expect($("#f-folder").value === "PC Backup", "a dashboard that backed up keeps “PC Backup” after switching to Mac");
$('[data-act="general"]').click(); await wait(30);
expect(/kept its folder names/.test($("#notice").textContent), "notice explains the names were kept");

w.close();
fs.rmSync(root, { recursive: true, force: true });
console.log(failures ? `${failures} FAILED` : "WINDOWS TEST PASS");
process.exit(failures ? 1 : 0);
