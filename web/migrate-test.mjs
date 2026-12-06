// Settings saved under the page's earlier storage name are moved to the new one once.
import fs from "node:fs";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";

let failures = 0;
const expect = (c, what) => { if (!c) { failures++; console.log("FAIL  " + what); } else console.log("PASS  " + what); };
const wait = ms => new Promise(r => setTimeout(r, ms));
const put = (db, entries) => new Promise((res, rej) => {
  const r = indexedDB.open(db, 1);
  r.onupgradeneeded = () => r.result.createObjectStore("kv");
  r.onsuccess = () => { const t = r.result.transaction("kv", "readwrite"); for (const [k, v] of entries) t.objectStore("kv").put(v, k); t.oncomplete = () => { r.result.close(); res(); }; t.onerror = () => rej(t.error); };
});
await put("kosha-web", [["app", { dashboards: [{ id: "d1", name: "Work files", sources: [], schedule: { kind: "manual" } }], general: { os: "mac" }, installID: "11111111-2222-3333-4444-555555555555" }],
                        ["history2", { d1: [{ id: "r1", started: "2026-11-27T10:00:00Z", finished: "2026-11-27T10:01:00Z", outcome: "success", sources: [], issues: [] }] }]]);
const dom = new JSDOM(fs.readFileSync("onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/onedrive-backup.html",
  beforeParse(w) {
    w.indexedDB = globalThis.indexedDB; w.IDBKeyRange = globalThis.IDBKeyRange; w.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w, "crypto", { value: globalThis.crypto });
    w.TransformStream = TransformStream; w.ReadableStream = ReadableStream; w.WritableStream = WritableStream;
    w.showDirectoryPicker = async () => null;
  },
});
const d = dom.window.document;
await wait(400);
expect([...d.querySelectorAll(".dash-link")].some(e => e.textContent.includes("Work files")), "dashboard from the old storage shows up");
d.querySelector(".dash-link").click(); await wait(40);
d.querySelector('#tabs [data-page="history"]').click(); await wait(40);
expect(d.querySelectorAll(".run").length === 1, "its history came along");
const names = (await indexedDB.databases()).map(x => x.name);
expect(names.includes("onedrive-backup") && !names.includes("kosha-web"), "old storage removed: " + names.join(", "));
const leak = d.documentElement.outerHTML.replace(/<script>[\s\S]*?<\/script>/g, "").match(/.{0,40}(kosha|arcmac).{0,40}/i);
expect(!leak && !d.querySelector("svg, link[rel=icon], img"), "no old name, arcmac or logo anywhere on the page" + (leak ? ": " + leak[0] : ""));
expect(d.title === "OneDrive Backup" && d.querySelector(".brand b").textContent === "OneDrive Backup", "title and sidebar say OneDrive Backup");
dom.window.close();
console.log(failures ? `${failures} FAILED` : "MIGRATE TEST PASS");
process.exit(failures ? 1 : 0);
