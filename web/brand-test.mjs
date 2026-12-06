// The arcmac build: logo, credit and contact in every place they belong; the tool itself unchanged.
import fs from "node:fs";
import { JSDOM } from "jsdom";
import "fake-indexeddb/auto";

let failures = 0;
const expect = (c, what) => { if (!c) { failures++; console.log("FAIL  " + what); } else console.log("PASS  " + what); };
const wait = ms => new Promise(r => setTimeout(r, ms));
const html = fs.readFileSync("arcmac-onedrive-backup.html", "utf8");
let downloaded = null;
const dom = new JSDOM(html, {
  runScripts: "dangerously", pretendToBeVisual: true, url: "file:///Users/me/arcmac-onedrive-backup.html",
  beforeParse(w) {
    w.indexedDB = globalThis.indexedDB; w.IDBKeyRange = globalThis.IDBKeyRange; w.structuredClone = globalThis.structuredClone;
    Object.defineProperty(w, "crypto", { value: globalThis.crypto });
    w.TransformStream = TransformStream; w.ReadableStream = ReadableStream; w.WritableStream = WritableStream;
    w.showDirectoryPicker = async () => null;
    w.URL.createObjectURL = blob => { downloaded = blob; return "blob:x"; };
    w.URL.revokeObjectURL = () => {};
    w.HTMLAnchorElement.prototype.click = function () { downloaded = { blob: downloaded, name: this.download }; };
    w.onerror = m => { failures++; console.log("FAIL  page error: " + m); };
  },
});
const w = dom.window, d = w.document;
await wait(300);
expect(d.title === "OneDrive Backup · arcmac", "window title: " + d.title);
expect(/^data:image\/svg\+xml,/.test(d.querySelector('link[rel="icon"]')?.getAttribute("href") || ""), "arcmac logo as the tab icon");
expect(d.querySelector(".brand .brand-logo svg[aria-label='arcmac']"), "arcmac logo in the sidebar");
expect(/^by arcmac · for (Mac|Windows)$/.test(d.querySelector("#brand-sub").textContent), "sidebar: " + d.querySelector("#brand-sub").textContent);
const foot = d.querySelector(".foot");
expect(/Created by arcmac\.app/.test(foot.textContent) && foot.querySelector('a[href="mailto:support@arcmac.app"]') && foot.querySelector('a[href="https://arcmac.app"]'), "footer credit with site and contact links");
d.querySelector('[data-act="home"]').click(); await wait(50);
expect(/OneDrive Backup by arcmac\.app/.test(d.querySelector("#page").textContent), "All Dashboards names the maker");
d.querySelector('[data-act="general"]').click(); await wait(50);
const about = d.querySelector(".about");
expect(about && about.querySelector(".about-logo svg") && /Created by arcmac\.app/.test(about.textContent) && about.querySelector('a[href="mailto:support@arcmac.app"]'), "About card in General with logo, credit and contact");
expect(/arcmac-onedrive-backup\.html/.test(d.querySelector("#page").textContent), "privacy advice names this file");
const ids = [...d.querySelectorAll("svg [id]")].map(e => e.id);
expect(ids.length && new Set(ids).size === ids.length, "logo drawn twice without clashing ids");
expect(!/kosha/i.test(d.documentElement.outerHTML.replace(/<script>[\s\S]*?<\/script>/g, "")), "no old Kosha name on the page");
const ext = [...html.matchAll(/\b(?:src|href)="(https?:[^"]+)"/g)].map(m => m[1]);
expect(ext.every(u => u === "https://arcmac.app"), "only outgoing link is arcmac.app (nothing loaded from the web): " + ext.join(", "));
expect(/connect-src 'none'/.test(html) && /img-src data:/.test(html), "CSP still blocks network requests");
w.close();
console.log(failures ? `${failures} FAILED` : "BRAND TEST PASS");
process.exit(failures ? 1 : 0);
