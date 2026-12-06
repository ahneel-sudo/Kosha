// Another local HTML file shares onedrive-backup.html's IndexedDB in Chrome (all file:// pages use one store).
// This plants a tampered history entry and settings, then opens onedrive-backup.html.
import fs from "node:fs";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";

// Mode "new" plants the current storage format, otherwise the older one (moved into dashboard 1 on load).
const mode = process.argv[3] || "old";
// "legacy-db": the tampered data sits under the page's earlier storage name and is moved over on load.
const dbName = mode === "legacy-db" ? "kosha-web" : "onedrive-backup";
await new Promise((res, rej) => {
  const r = indexedDB.open(dbName, 1);
  r.onupgradeneeded = () => r.result.createObjectStore("kv");
  r.onsuccess = () => {
    const t = r.result.transaction("kv", "readwrite");
    const kv = t.objectStore("kv");
    const run = { id: "x", started: new Date().toISOString(), finished: new Date().toISOString(),
                  outcome: 'success" data-pwned-history="1', sources: [], issues: [], issueCount: 0, removed: [] };
    const evilSchedule = { kind: "daily", hour: '1"><b data-pwned-settings="1">', minute: 0,
                           times: [{ hour: '1"><b data-pwned-settings="1">', minute: 0 }], days: ['"><b data-pwned-settings="1">'] };
    if (mode === "new") {
      kv.put({ dashboards: [{ id: 'd" data-pwned-settings="1', name: '<b data-pwned-settings="1">x</b>', sources: [], schedule: evilSchedule }],
               general: { keepAwake: "x" }, installID: "a" }, "app");
      kv.put({ 'd" data-pwned-settings="1': [run] }, "history2");
    } else {
      kv.put([run], "history");
      kv.put({ sources: [], schedule: evilSchedule, backupFolderName: "Mac Backup", computerName: "M", excludes: [], installID: "a" }, "settings");
    }
    t.oncomplete = () => { r.result.close(); res(); };
    t.onerror = () => rej(t.error);
  };
});
const dom = new JSDOM(fs.readFileSync(process.argv[2] || "onedrive-backup.html", "utf8"), {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/onedrive-backup.html",
  beforeParse(w) {
    w.indexedDB = globalThis.indexedDB; w.IDBKeyRange = globalThis.IDBKeyRange; w.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w, "crypto", { value: globalThis.crypto });
    w.TransformStream = TransformStream; w.ReadableStream = ReadableStream; w.WritableStream = WritableStream;
    w.showDirectoryPicker = async () => null;
  },
});
const d = dom.window.document;
const wait = ms => new Promise(r => setTimeout(r, ms));
await wait(300);
const found = [];
const look = where => {
  if (d.querySelector("[data-pwned-history]")) found.push(`history outcome injected (${where})`);
  if (d.querySelector("[data-pwned-settings]")) found.push(`stored settings injected (${where})`);
};
look("start");
for (const act of ["home", "general"]) { d.querySelector(`[data-act="${act}"]`)?.click(); await wait(60); look(act); }
d.querySelector(".dash-link")?.click(); await wait(60);
for (const page of ["overview", "folders", "history", "settings"]) { d.querySelector(`#tabs [data-page="${page}"]`)?.click(); await wait(60); look(page); }
const blank = !d.querySelector("#page").innerHTML.trim();
console.log(found.length ? "INJECTED: " + found.join("; ") : "no injection", blank ? "(page blank)" : "");
dom.window.close();
process.exit(found.length ? 1 : 0);
