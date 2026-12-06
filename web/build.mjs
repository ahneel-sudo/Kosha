// Builds two single-file pages from one source:
//   onedrive-backup.html          no maker branding
//   arcmac-onedrive-backup.html   arcmac logo, credit and contact throughout
import fs from "node:fs";
import crypto from "node:crypto";
import { arcmacLogo } from "./brand/logo.mjs";

const shell = fs.readFileSync("shell.html", "utf8");
const engine = fs.readFileSync("engine.js", "utf8");
const ui = fs.readFileSync("ui.js", "utf8");
if (/<\/script/i.test(engine + ui)) throw new Error("script text contains </script");

const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const BRANDS = {
  plain: {
    out: "onedrive-backup.html",
    brand: { name: "OneDrive Backup", title: "OneDrive Backup", short: "OneDrive Backup", file: "onedrive-backup", fileName: "onedrive-backup.html", maker: null },
    logo: "", favicon: "", foot: "",
  },
  arcmac: {
    out: "arcmac-onedrive-backup.html",
    brand: { name: "OneDrive Backup", title: "OneDrive Backup · arcmac", short: "arcmac OneDrive Backup", file: "arcmac-onedrive-backup",
             fileName: "arcmac-onedrive-backup.html", maker: "arcmac", site: "https://arcmac.app", siteLabel: "arcmac.app",
             contact: "support@arcmac.app", logHeader: "OneDrive Backup by arcmac.app · support@arcmac.app" },
    logo: `<span class="brand-logo">${arcmacLogo("sb")}</span>`,
    favicon: `<link rel="icon" href="data:image/svg+xml,${encodeURIComponent(arcmacLogo("fv"))}">`,
    foot: `<span class="maker">Created by <a href="https://arcmac.app" target="_blank" rel="noopener noreferrer">arcmac.app</a> · <a href="mailto:support@arcmac.app">support@arcmac.app</a></span>`,
  },
};

const hash = t => `'sha256-${crypto.createHash("sha256").update(t, "utf8").digest("base64")}'`;
for (const [key, b] of Object.entries(BRANDS)) {
  // The page reads BRAND; the logo is a function so it can be drawn with its own ids.
  const brandJS = `const BRAND = Object.freeze({ ...${JSON.stringify(b.brand)}, logo: ${b.brand.maker ? `p => ${JSON.stringify(arcmacLogo("@@"))}.replaceAll("@@", p)` : `() => ""`} });\n`;
  let html = shell
    .replaceAll("/*TITLE*/", esc(b.brand.title))
    .replace("/*FAVICON*/", () => b.favicon)
    .replace("/*LOGO*/", () => b.logo)
    .replace("/*FOOT*/", () => b.foot)
    .replace("/*ENGINE*/", () => engine)
    .replace("/*UI*/", () => brandJS + ui);
  const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
  if (scripts.length !== 2) throw new Error(`expected 2 scripts, found ${scripts.length}`);
  html = html.replace("/*CSP_HASHES*/", scripts.map(hash).join(" "));
  // Checks: hashes match, no unsafe-inline scripts, no inline handlers, no leftover placeholders.
  const csp = html.match(/Content-Security-Policy" content="([^"]+)"/)[1];
  for (const m of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) if (!csp.includes(hash(m[1]))) throw new Error("CSP hash mismatch");
  if (csp.split("script-src")[1].split(";")[0].includes("unsafe-inline")) throw new Error("script-src must not allow unsafe-inline");
  if (/\son[a-z]+=/i.test(html.replace(/<script>[\s\S]*?<\/script>/g, ""))) throw new Error("inline event handler in markup");
  if (/\/\*(TITLE|FAVICON|LOGO|FOOT|ENGINE|UI|CSP_HASHES)\*\//.test(html)) throw new Error("placeholder left in " + b.out);
  if (key === "plain" && /arcmac/i.test(html)) throw new Error("arcmac found in the plain build");
  fs.writeFileSync(b.out, html);
  console.log(b.out, fs.statSync(b.out).size, "bytes");
}
