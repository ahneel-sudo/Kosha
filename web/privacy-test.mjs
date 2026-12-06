// "Remember folders between visits" off: handles never reach the shared storage, and re-adding reattaches.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";
import { DirHandle } from "./fakefs.mjs";

const root = fs.mkdtempSync(path.join(os.tmpdir(), "odbpriv-"));
fs.mkdirSync(path.join(root, "Movies"));
let failures = 0;
const expect = (c, what) => { if (!c) { failures++; console.log("FAIL  " + what); } else console.log("PASS  " + what); };
const wait = ms => new Promise(r => setTimeout(r, ms));
const until = async (fn, ms = 3000) => { const t = Date.now(); while (!fn()) { if (Date.now() - t > ms) return false; await wait(25); } return true; };
const readStore = key => new Promise((res, rej) => {
  const r = indexedDB.open("onedrive-backup", 1);
  r.onsuccess = () => { const g = r.result.transaction("kv").objectStore("kv").get(key); g.onsuccess = () => { r.result.close(); res(g.result); }; g.onerror = () => rej(g.error); };
  r.onerror = () => rej(r.error);
});
const open = picks => new JSDOM(fs.readFileSync(process.env.PAGE || "onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/onedrive-backup.html",
  beforeParse(w) {
    w.indexedDB = globalThis.indexedDB; w.IDBKeyRange = globalThis.IDBKeyRange; w.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w, "crypto", { value: globalThis.crypto });
    w.TransformStream = TransformStream; w.ReadableStream = ReadableStream; w.WritableStream = WritableStream;
    w.showDirectoryPicker = async () => picks.shift();
    w.confirm = () => true;
  },
});

// Visit 1: switch "Remember folders" off, then add Movies.
let dom = open([new DirHandle(path.join(root, "Movies"))]);
let d = dom.window.document;
await until(() => d.querySelector("#page").innerHTML);
d.querySelector('[data-act="general"]').click();
await wait(50);
const box = d.querySelector('[data-field="rememberFolders"]');
box.checked = false; box.dispatchEvent(new dom.window.Event("change", { bubbles: true }));
await wait(100);
d.querySelector('.dash-link').click();
await wait(30);
d.querySelector('#tabs [data-page="folders"]').click();
await wait(50);
d.querySelector('[data-act="pick-source"][data-start="documents"]').click();
await until(() => d.querySelector("#page").textContent.includes("Movies"));
await wait(100);
const stored = await readStore("app");
const ds = stored.dashboards[0];
expect(stored.general.rememberFolders === false, "setting saved");
expect(ds.sources.length === 1 && ds.sources[0].name === "Movies", "folder listed in storage");
expect(ds.sources[0].handle === null, "folder handle NOT in the shared storage");
dom.window.close();

// Visit 2: the folder is listed but needs adding again; picking it reattaches instead of duplicating.
dom = open([new DirHandle(path.join(root, "Movies"))]);
d = dom.window.document;
await until(() => d.querySelector("#page").innerHTML);
d.querySelector('.dash-link').click();
await wait(30);
d.querySelector('#tabs [data-page="folders"]').click();
await wait(50);
expect(/drag it into the box below again/.test(d.querySelector("#page").textContent), "asks to add the folder again");
d.querySelector('[data-act="pick-source"][data-start="documents"]').click();
await until(() => !/drag it into the box below again/.test(d.querySelector("#page").textContent));
expect(d.querySelectorAll(".folder").length === 1, "reattached, not duplicated");
dom.window.close();

fs.rmSync(root, { recursive: true, force: true });
console.log(failures ? `${failures} FAILED` : "PRIVACY TEST PASS");
process.exit(failures ? 1 : 0);
