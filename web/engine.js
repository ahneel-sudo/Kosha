// ---- OneDrive Backup engine: no DOM here, so it can be tested outside the browser ----
"use strict";

const Engine = (() => {
  const OWNER_FILE = ".onedrive-backup-owner";
  /// The marker's earlier name, also written by the Mac app version: still read,
  /// so the two never share one computer folder by accident.
  const LEGACY_OWNER_FILE = ".kosha-owner";
  const ISSUE_LIMIT = 300;
  const DEFAULT_EXCLUDES = [
    ".DS_Store", ".localized", "Icon\r", "._*", "*.tmp", "~$*", ".Trash", ".Trashes", "*.icloud",
    ".TemporaryItems", ".Spotlight-V100", ".fseventsd", "*.crdownload", "*.download", "*.part", "*.crswap",
    // Windows housekeeping files
    "Thumbs.db", "ehthumbs.db", "desktop.ini", "$RECYCLE.BIN", "System Volume Information",
  ];
  const WINDOWS_EXCLUDES = ["Thumbs.db", "ehthumbs.db", "desktop.ini", "$RECYCLE.BIN", "System Volume Information"];
  const DEFAULT_FOLDERS = ["Desktop", "Documents", "Movies", "Music", "Downloads"];

  // ---- OneDrive for work or school name rules ----
  const INVALID = new Set(['"', "*", ":", "<", ">", "?", "/", "\\", "|"]);
  const RESERVED = new Set([".lock", "con", "prn", "aux", "nul", "desktop.ini",
    ...[0, 1, 2, 3, 4, 5, 6, 7, 8, 9].flatMap(n => [`com${n}`, `lpt${n}`])]);
  const MAX_FILE = 250 * 1024 ** 3;
  const MAX_PATH = 400;

  function nameProblem(name) {
    for (const ch of name) if (INVALID.has(ch)) return `name contains "${ch}", which OneDrive does not allow`;
    const lower = name.toLowerCase();
    if (RESERVED.has(lower)) return `"${name}" is a name OneDrive reserves`;
    if (name.startsWith("~$")) return "names starting with ~$ are Office lock files OneDrive skips";
    if (lower.includes("_vti_")) return "names containing _vti_ are not allowed in OneDrive";
    if (name !== name.trim()) return "name starts or ends with a space";
    return null;
  }

  function pathProblem(pathInOneDrive, size) {
    for (const part of pathInOneDrive.split("/")) {
      const p = nameProblem(part);
      if (p) return p;
    }
    if ([...pathInOneDrive].length > MAX_PATH) return `path is ${[...pathInOneDrive].length} characters; OneDrive allows ${MAX_PATH}`;
    if (size > MAX_FILE) return "file is larger than 250 GB, OneDrive's limit";
    return null;
  }

  /// A folder name this tool creates itself, made safe for OneDrive.
  function safeName(name, fallback) {
    let out = [...(name || "")].map(c => (INVALID.has(c) ? "-" : c)).join("").trim();
    while (out.endsWith(".")) out = out.slice(0, -1);
    if (!out || nameProblem(out)) return fallback;
    return out;
  }

  /// Names the OneDrive app gives its folders: OneDrive, OneDrive-YourOrg, OneDrive - YourOrg.
  function isOneDriveFolderName(name) {
    return /^OneDrive($|-| - )/i.test(name || "");
  }

  function isSharedLibraryName(name) {
    return /sharedlibraries/i.test(name || "");
  }

  // ---- Exclusions: shell wildcards matched against one name, ignoring case ----
  function globToRegExp(glob) {
    let re = "";
    for (let i = 0; i < glob.length; i++) {
      const c = glob[i];
      if (c === "*") re += ".*";
      else if (c === "?") re += ".";
      else if (c === "[") {
        const end = glob.indexOf("]", i + 1);
        if (end > i + 1) {
          let body = glob.slice(i + 1, end).replace(/\\/g, "\\\\");
          if (body.startsWith("!")) body = "^" + body.slice(1); // [!abc]: none of these, as in the Mac app
          re += "[" + body + "]";
          i = end;
        }
        else re += "\\[";
      } else re += c.replace(/[.+^${}()|\\\]]/g, "\\$&");
    }
    return new RegExp("^" + re + "$", "is");
  }

  function makeExcluder(patterns, skipHidden) {
    const res = (patterns || []).map(p => p.trim()).filter(Boolean)
      .map(p => (p === "Icon\\r" ? "Icon\r" : p)).map(globToRegExp);
    return name => (skipHidden && name.startsWith(".")) || res.some(r => r.test(name));
  }

  /// How relative paths are compared for mirror deletion: the Mac's disk ignores case.
  const matchKey = rel => rel.normalize("NFC").toLowerCase();

  // ---- Schedule: due when the next time after the last good backup has passed ----
  function nextRun(schedule, lastRun) {
    if (!schedule || schedule.kind === "manual") return null;
    if (lastRun == null) return new Date(0);
    const last = new Date(lastRun);
    if (schedule.kind === "hourly") return new Date(last.getTime() + 3600e3);
    if (schedule.kind === "every6Hours") return new Date(last.getTime() + 6 * 3600e3);
    // daily: the first chosen time, on a chosen day, after the last backup
    const times = scheduleTimes(schedule);
    const days = Array.isArray(schedule.days) && schedule.days.length ? schedule.days : [0, 1, 2, 3, 4, 5, 6];
    for (let offset = 0; offset <= 7; offset++) {
      const day = new Date(last.getFullYear(), last.getMonth(), last.getDate() + offset);
      if (!days.includes(day.getDay())) continue;
      for (const t of times) {
        const at = new Date(day.getFullYear(), day.getMonth(), day.getDate(), t.hour, t.minute, 0, 0);
        if (at > last) return at;
      }
    }
    return null;
  }

  /// The daily times, sorted; older plans stored a single hour and minute.
  function scheduleTimes(schedule) {
    const list = Array.isArray(schedule.times) && schedule.times.length
      ? schedule.times
      : [{ hour: schedule.hour ?? 13, minute: schedule.minute ?? 0 }];
    return list.slice().sort((a, b) => a.hour * 60 + a.minute - (b.hour * 60 + b.minute));
  }
  const isDue = (schedule, lastRun, now = new Date()) => {
    const n = nextRun(schedule, lastRun);
    return n != null && n <= now;
  };

  /// The last run that counts for the schedule: a full backup that got files
  /// across. A "Back Up Selected" run only covered some folders, so it doesn't.
  const lastFullBackup = history => (history || []).find(r => (r.outcome === "success" || r.outcome === "partial") && !r.selection);

  /// Which dashboards a scheduled check should start now. Skips dashboards that
  /// are busy, never backed up by hand, have nothing to back up, or failed or
  /// were stopped in the last hour.
  function dueDashboards(dashboards, historyOf, now = new Date(), isBusy = () => false) {
    const due = [];
    for (const d of dashboards) {
      if (isBusy(d.id)) continue;
      const history = historyOf(d.id) || [];
      if (!d.oneDrive || !d.sources.some(s => s.enabled)) continue;    // nothing to do: never record a failure for it
      const last = history[0];
      if (last && (last.outcome === "failed" || last.outcome === "cancelled") && now - new Date(last.finished) < 3600e3) continue;
      const base = scheduleBase(d, history);
      if (base == null) continue;                                      // no start point yet (set when the schedule is saved)
      if (isDue(d.schedule, base, now)) due.push(d.id);
    }
    return due;
  }

  /// Where the schedule counts from: the later of the last full backup and the
  /// moment the schedule was set, so changing the time never fires a backup
  /// for a time that has already passed today.
  function scheduleBase(d, history) {
    const full = lastFullBackup(history);
    const a = full ? Date.parse(full.finished) : null;
    const b = d.schedule.since ? Date.parse(d.schedule.since) : null;
    if (a == null && b == null) return null;
    return new Date(Math.max(a ?? -Infinity, b ?? -Infinity));
  }

  /// One plain sentence on whether and when the schedule will run, for the page.
  /// `needsAccess`: Chrome must be asked again before files can be read.
  function scheduleStatus(d, history, now = new Date(), { needsAccess = false, busy = false } = {}) {
    if (d.schedule.kind === "manual") return { state: "off", text: "No schedule: backs up only when you click Back Up Now." };
    if (busy) return { state: "running", text: "Backing up now." };
    if (!d.oneDrive) return { state: "blocked", text: "Schedule paused: choose the OneDrive folder first." };
    if (!d.sources.length) return { state: "blocked", text: "Schedule paused: add folders to back up first." };
    if (!d.sources.some(s => s.enabled)) return { state: "blocked", text: "Schedule paused: every folder is switched off." };
    const last = (history || [])[0];
    if (last && (last.outcome === "failed" || last.outcome === "cancelled") && now - new Date(last.finished) < 3600e3) {
      return { state: "waiting", text: `The last backup ${last.outcome === "failed" ? "failed" : "was stopped"}, so the schedule tries again after ${new Date(Date.parse(last.finished) + 3600e3).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })}.`, retry: new Date(Date.parse(last.finished) + 3600e3) };
    }
    const base = scheduleBase(d, history);
    const next = base == null ? null : nextRun(d.schedule, base);
    if (!next) return { state: "blocked", text: "No scheduled time found: check the days and times." };
    if (needsAccess) {
      return { state: "access", next, text: next <= now
        ? "A scheduled backup is due, but Chrome needs you to click Allow Access first."
        : "Chrome needs you to click Allow Access, or the next scheduled backup can't run." };
    }
    if (next <= now) return { state: "due", next, text: "A scheduled backup is due and starts within a minute." };
    return { state: "ok", next, text: "" };
  }

  /// A time for "Add a time": four hours after the last one, or the next free hour after that.
  function nextFreeTime(times) {
    const taken = new Set(times.map(t => t.hour * 60 + t.minute));
    const last = times[times.length - 1] || { hour: 13, minute: 0 };
    for (let step = 4; step < 28; step++) {
      const hour = (last.hour + step) % 24;
      if (!taken.has(hour * 60 + last.minute)) return { hour, minute: last.minute };
    }
    return null;
  }

  // ---- Helpers over File System Access handles ----
  async function childDir(dir, name, create) {
    try { return await dir.getDirectoryHandle(name, { create }); }
    catch (e) { if (!create && (e.name === "NotFoundError" || e.name === "TypeMismatchError")) return null; throw e; }
  }
  async function childFile(dir, name) {
    try { return await dir.getFileHandle(name); }
    catch (e) { if (e.name === "NotFoundError" || e.name === "TypeMismatchError") return null; throw e; }
  }
  const describe = e => {
    if (!e) return "unknown error";
    switch (e.name) {
      case "NotAllowedError": return "permission denied";
      case "NotFoundError": return "the file or folder disappeared while backing up";
      case "NotReadableError": return "the file changed or could not be read (it is retried next time)";
      case "QuotaExceededError": return "the disk is full";
      case "InvalidModificationError": return "the file is in use";
      case "AbortError": return "stopped";
      default: return e.message || String(e);
    }
  };

  // ---- Owner marker: which install backs up into a computer folder ----
  const isoNoMillis = d => d.toISOString().replace(/\.\d{3}Z$/, "Z");

  async function claimOwner(root, installID, computerName) {
    const fh = await root.getFileHandle(OWNER_FILE, { create: true });
    const w = await fh.createWritable();
    await w.write(JSON.stringify({ claimed: isoNoMillis(new Date()), computerName, installID: installID.toUpperCase() }, null, 2));
    await w.close();
  }

  /// "ours" | {other: name} | {error: text}
  async function checkOwner(root, installID, computerName) {
    for (const name of [OWNER_FILE, LEGACY_OWNER_FILE]) {
      const fh = await childFile(root, name);
      if (!fh) continue;
      try {
        const c = JSON.parse(await (await fh.getFile()).text());
        if (String(c.installID).toLowerCase() !== installID.toLowerCase()) return { other: c.computerName || "another computer" };
        if (name === OWNER_FILE) return "ours";
        break; // ours under the old name: write the new one below
      } catch (e) {
        let others = 0;
        for await (const [n] of root.entries()) if (n !== OWNER_FILE && n !== LEGACY_OWNER_FILE && n !== ".DS_Store") others++;
        if (others) return { error: `the owner marker is damaged (${describe(e)})` };
      }
    }
    try { await claimOwner(root, installID, computerName); return "ours"; }
    catch (e) { return { error: describe(e) }; }
  }

  // ---- The backup ----
  /**
   * settings: { sources:[{id,name,backupName,enabled,handle}], oneDrive: handle, backupFolderName,
   *             computerName, deletionPolicy:'keep'|'mirror', excludes:[], skipHidden, installID }
   * opts: { onProgress(state), signal (AbortSignal), canRead(source) -> Promise<bool>, guardShare, guardMinimum }
   */
  async function runBackup(settings, opts = {}) {
    const started = new Date();
    const signal = opts.signal;
    const stopped = () => signal && signal.aborted;
    const state = { phase: "preparing", sourceName: "", currentItem: "", filesScanned: 0,
                    filesToCopy: 0, bytesToCopy: 0, filesCopied: 0, bytesCopied: 0 };
    const progress = () => opts.onProgress && opts.onProgress({ ...state });
    const issues = [];
    let issueCount = 0;
    const addIssue = (kind, path, reason) => { issueCount++; if (issues.length < ISSUE_LIMIT) issues.push({ kind, path, reason }); };
    const removed = [];
    const finish = (outcome, sources, message, extra = {}) => ({
      id: crypto.randomUUID(), started: started.toISOString(), finished: new Date().toISOString(),
      outcome, sources, issues, issueCount, message: message || null, removed, ...extra,
    });
    const guardShare = opts.guardShare ?? 0.5;
    const guardMinimum = opts.guardMinimum ?? 100;

    progress();
    const od = settings.oneDrive;
    if (!od) return finish("failed", [], "Choose your OneDrive folder first.");
    if (isSharedLibraryName(od.name)) {
      return finish("failed", [], `"${od.name}" is a shared SharePoint library that colleagues can open. Choose your own OneDrive folder.`);
    }
    const folderName = safeName(settings.backupFolderName, settings.fallbackFolder || "Mac Backup");
    const macName = safeName(settings.computerName, settings.fallbackComputer || "My Mac");

    let root;
    try {
      // Handles point at the real folder: if OneDrive's folder was removed
      // (signed out), these calls fail instead of recreating it locally.
      root = await childDir(await childDir(od, folderName, true), macName, true);
    } catch (e) {
      return finish("failed", [], `Could not open the OneDrive folder: ${describe(e)}. Open the OneDrive app, sign in, and choose the folder again if needed.`);
    }
    const owner = await checkOwner(root, settings.installID, macName);
    if (owner !== "ours") {
      if (owner.other) {
        return finish("failed", [], `Another install ("${owner.other}") already backs up to ${folderName}/${macName}: another computer with the same folder name${settings.macAppHint === false ? "" : ", or the Mac app version on this one"}. Rename this computer's folder, or take the folder over.`, { otherOwner: owner.other });
      }
      return finish("failed", [], `Could not read or write the owner marker in the backup folder: ${owner.error}`);
    }

    const excluded = makeExcluder(settings.excludes ?? DEFAULT_EXCLUDES, settings.skipHidden);
    const enabled = (settings.sources || []).filter(s => s.enabled);
    if (!enabled.length) return finish("failed", [], "No folders are switched on for backup.");

    // 1. Scan
    state.phase = "scanning";
    const scanned = [];
    for (const src of enabled) {
      if (stopped()) break;
      state.sourceName = src.name;
      progress();
      const rep = { name: src.backupName, path: src.name, filesSeen: 0, copied: 0, unchanged: 0, skipped: 0,
                    failed: 0, deleted: 0, bytesCopied: 0, unreadable: false, incomplete: false, note: null };
      const s = { src, rep, work: [], seen: new Set(), dest: null, active: true, errors: 0 };
      scanned.push(s);
      if (!src.handle || (opts.canRead && !(await opts.canRead(src)))) {
        rep.unreadable = true; s.active = false;
        rep.note = "Chrome needs permission to read this folder again. Click Allow Access on the Overview.";
        continue;
      }
      try { s.dest = await childDir(root, src.backupName, true); }
      catch (e) { rep.unreadable = true; s.active = false; rep.note = `Could not create its backup folder: ${describe(e)}`; continue; }
      await scanDir(s, src.handle, "", s.dest);
      if (s.errors) {
        // Partly read: the rest is backed up, but mirror deletion skips this folder.
        rep.incomplete = true;
        rep.note = `${s.errors} item(s) could not be read, so removing deleted files is skipped for this folder this time.`;
      }
    }
    if (stopped()) return finish("cancelled", scanned.map(s => s.rep));

    async function scanDir(s, dir, prefix, destDir) {
      let entries;
      try {
        entries = [];
        for await (const entry of dir.entries()) entries.push(entry);
      } catch (e) {
        s.errors++; s.rep.failed++; addIssue("failed", prefix || s.src.name, `could not list folder: ${describe(e)}`);
        return;
      }
      entries.sort((a, b) => a[0].localeCompare(b[0]));
      for (const [name, handle] of entries) {
        if (stopped()) return;
        const rel = prefix ? `${prefix}/${name}` : name;
        if (excluded(name)) continue;
        if (handle.kind === "directory") {
          if (/\.app$/i.test(name)) {
            s.rep.skipped++; addIssue("skipped", `${s.src.name}/${rel}`, "app bundle; reinstall apps instead of backing them up");
            continue;
          }
          const p = nameProblem(name);
          if (p) { s.rep.skipped++; addIssue("skipped", `${s.src.name}/${rel}`, "folder skipped: " + p); continue; }
          let childDest = null;
          if (destDir) {
            try { childDest = await childDir(destDir, name, false); } catch { childDest = null; }
          }
          await scanDir(s, handle, rel, childDest);
          continue;
        }
        let file;
        try { file = await handle.getFile(); }
        catch (e) {
          // Unreadable: counted as an error so mirror deletion leaves this folder alone.
          s.errors++; s.rep.failed++; addIssue("failed", `${s.src.name}/${rel}`, describe(e));
          continue;
        }
        s.rep.filesSeen++;
        s.seen.add(matchKey(rel));
        state.filesScanned++;
        state.currentItem = rel;
        progress();
        const problem = pathProblem(`${folderName}/${macName}/${s.src.backupName}/${rel}`, file.size);
        if (problem) { s.rep.skipped++; addIssue("skipped", `${s.src.name}/${rel}`, problem); continue; }
        if (destDir && await isUnchanged(destDir, name, file)) { s.rep.unchanged++; continue; }
        s.work.push({ handle, rel, name, dirRel: prefix, size: file.size, lastModified: file.lastModified });
        state.filesToCopy++;
        state.bytesToCopy += file.size;
      }
    }

    // A browser cannot set a file's modification date, so the backup copy is
    // current when it has the same size and was written after the original
    // last changed. Only metadata is read: online-only copies are not downloaded.
    async function isUnchanged(destDir, name, file) {
      try {
        const fh = await childFile(destDir, name);
        if (!fh) return false;
        const d = await fh.getFile();
        return d.size === file.size && d.lastModified >= file.lastModified;
      } catch { return false; }
    }

    // 2. Copy
    let oneDriveGone = false;
    const oneDriveStillThere = async () => {
      try { await od.getDirectoryHandle(folderName); return true; } catch { return false; }
    };
    state.phase = "copying";
    state.currentItem = "";
    progress();
    for (const s of scanned) {
      if (!s.active || stopped() || oneDriveGone) continue;
      state.sourceName = s.rep.name;
      const dirCache = new Map([["", s.dest]]);
      const destDirFor = async rel => {
        if (dirCache.has(rel)) return dirCache.get(rel);
        const cut = rel.lastIndexOf("/");
        const parent = await destDirFor(cut < 0 ? "" : rel.slice(0, cut));
        const d = await childDir(parent, cut < 0 ? rel : rel.slice(cut + 1), true);
        dirCache.set(rel, d);
        return d;
      };
      for (const item of s.work) {
        if (stopped() || oneDriveGone) break;
        state.currentItem = item.rel;
        progress();
        const before = state.bytesCopied;
        let dir = null, created = false;
        try {
          const file = await item.handle.getFile();
          if (file.lastModified !== item.lastModified || file.size !== item.size) {
            throw Object.assign(new Error("changed since the scan; it is copied next time"), { name: "Changed" });
          }
          dir = await destDirFor(item.dirRel);
          // getFileHandle(create) makes an empty file at once. Remember whether
          // it is new, so a failed or stopped copy can take it away again.
          created = !(await childFile(dir, item.name));
          const fh = await dir.getFileHandle(item.name, { create: true });
          // Chrome writes into "<name>.crswap" beside the target and renames it
          // over the target on close: the finished file appears in one step and
          // a stopped copy leaves an existing backup copy as it was. The .crswap
          // file sits inside the OneDrive folder while it grows, though, so
          // OneDrive may start uploading it; a browser cannot write elsewhere.
          const writable = await fh.createWritable();
          const counter = new TransformStream({
            transform(chunk, ctl) { state.bytesCopied += chunk.byteLength; ctl.enqueue(chunk); progress(); },
          });
          await file.stream().pipeThrough(counter).pipeTo(writable, signal ? { signal } : undefined);
          s.rep.copied++;
          s.rep.bytesCopied += item.size;
        } catch (e) {
          state.bytesCopied = before + item.size;
          if (created && dir) { try { await dir.removeEntry(item.name); } catch { /* already gone */ } }
          if (stopped()) break;
          // Signed out of OneDrive mid-run? Stop once instead of failing every remaining file.
          if (!(await oneDriveStillThere())) { oneDriveGone = true; break; }
          s.rep.failed++;
          let reason = e.name === "Changed" ? e.message : describe(e);
          // Windows refuses paths longer than about 260 characters in many places. The
          // page can't see the full path, so this is a hint, not a diagnosis.
          const inOneDrive = `${folderName}/${macName}/${s.src.backupName}/${item.rel}`;
          if (settings.longPathHint && e.name !== "Changed" && inOneDrive.length > 180) {
            reason += ". The full path may be longer than Windows allows (about 260 characters); shorter folder names fix that";
          }
          addIssue("failed", `${s.src.name}/${item.rel}`, reason);
        }
        state.filesCopied++;
        state.bytesCopied = Math.max(state.bytesCopied, before + item.size);
      }
    }
    if (oneDriveGone) {
      return finish("failed", scanned.map(s => s.rep),
        "The OneDrive folder disappeared during the backup (signed out of OneDrive?). The backup stopped. Sign in again, choose the OneDrive folder again if asked, then back up.");
    }
    if (stopped()) return finish("cancelled", scanned.map(s => s.rep));

    // 3. Mirror deletions
    if (settings.deletionPolicy === "mirror") {
      state.phase = "cleaning";
      state.currentItem = "";
      progress();
      for (const s of scanned) {
        if (stopped()) break;
        if (!s.active || s.rep.unreadable || s.rep.incomplete || !s.dest) continue;
        state.sourceName = s.rep.name;
        progress();
        await mirror(s);
      }
    }

    async function mirror(s) {
      const files = [];
      let listError = false;
      async function walk(dir, prefix, parent) {
        let entries = [];
        try { for await (const e of dir.entries()) entries.push(e); }
        catch { listError = true; return; }
        for (const [name, h] of entries) {
          const rel = prefix ? `${prefix}/${name}` : name;
          if (h.kind === "directory") await walk(h, rel, dir);
          else files.push({ rel, name, dir });
        }
      }
      await walk(s.dest, "");
      if (listError) { s.rep.note = "Removing deleted files was skipped: the backup folder could not be listed completely."; return; }
      const orphans = files.filter(f => !s.seen.has(matchKey(f.rel)));
      if (orphans.length > guardMinimum && orphans.length > files.length * guardShare) {
        s.rep.note = `Removing deleted files was skipped: ${orphans.length} of ${files.length} backed-up files would go, which looks wrong. Check the folder, then remove them in OneDrive yourself if that is right.`;
        return;
      }
      const touched = new Set();
      for (const f of orphans) {
        if (stopped()) return;
        try {
          await f.dir.removeEntry(f.name);
          s.rep.deleted++;
          if (removed.length < ISSUE_LIMIT) removed.push(`${s.src.name}/${f.rel}`);
          const cut = f.rel.lastIndexOf("/");
          if (cut > 0) touched.add(f.rel.slice(0, cut));
        } catch (e) {
          addIssue("failed", `${s.src.name}/${f.rel}`, "could not remove from backup: " + describe(e));
        }
      }
      // Remove folders that became empty, deepest first.
      for (const rel of [...touched].sort((a, b) => b.length - a.length)) {
        let parts = rel.split("/");
        while (parts.length) {
          let parent = s.dest;
          try {
            for (const p of parts.slice(0, -1)) parent = await parent.getDirectoryHandle(p);
            await parent.removeEntry(parts[parts.length - 1]); // fails when not empty: that is the check
          } catch { break; }
          parts = parts.slice(0, -1);
        }
      }
    }

    const reps = scanned.map(s => s.rep);
    if (stopped()) return finish("cancelled", reps);
    const readable = scanned.filter(s => s.active && !s.rep.unreadable);
    let outcome = "success";
    if (!readable.length && reps.some(r => r.unreadable)) outcome = "failed";
    else if (reps.some(r => r.failed > 0 || r.unreadable || r.incomplete)) outcome = "partial";
    state.phase = "finishing";
    progress();
    return finish(outcome, reps);
  }

  // ---- Restore: copy a backed-up folder into a folder the person picks ----
  async function copyTree(from, to, onFile, signal) {
    let copied = 0, failed = [];
    async function walk(src, dst, prefix) {
      for await (const [name, h] of src.entries()) {
        if (signal && signal.aborted) return;
        if (name === OWNER_FILE || name === LEGACY_OWNER_FILE) continue;
        const rel = prefix ? `${prefix}/${name}` : name;
        try {
          if (h.kind === "directory") {
            await walk(h, await dst.getDirectoryHandle(name, { create: true }), rel);
          } else {
            const file = await h.getFile();
            const w = await (await dst.getFileHandle(name, { create: true })).createWritable();
            await file.stream().pipeTo(w);
            copied++;
            onFile && onFile(rel);
          }
        } catch (e) { failed.push(`${rel}: ${describe(e)}`); }
      }
    }
    await walk(from, to, "");
    return { copied, failed };
  }

  /// A name not yet used in `dir`: "Documents", "Documents 2", ...
  async function freeName(dir, name) {
    const taken = new Set();
    for await (const [n] of dir.entries()) taken.add(n.toLowerCase());
    if (!taken.has(name.toLowerCase())) return name;
    let i = 2;
    while (taken.has(`${name} ${i}`.toLowerCase())) i++;
    return `${name} ${i}`;
  }

  // ---- Checking what comes back from storage ----
  // Every local file:// page in Chrome shares one storage area, so another
  // HTML file on this computer can write to this tool's. Nothing read back is trusted:
  // values of the wrong type or outside the allowed set are reset or dropped.
  const OUTCOMES = new Set(["success", "partial", "failed", "cancelled"]);
  const KINDS = new Set(["skipped", "failed"]);
  const SCHEDULES = new Set(["manual", "hourly", "every6Hours", "daily"]);
  const str = (v, max = 4096) => (typeof v === "string" ? v.slice(0, max) : "");
  const int = (v, lo, hi, dflt) => (Number.isInteger(v) && v >= lo && v <= hi ? v : dflt);
  const num = v => (typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : 0);
  const bool = (v, dflt) => (typeof v === "boolean" ? v : dflt);
  const iso = v => (typeof v === "string" && !Number.isNaN(Date.parse(v)) ? new Date(v).toISOString() : null);
  const isDirHandle = h => !!h && typeof h === "object" && h.kind === "directory" &&
    typeof h.getDirectoryHandle === "function" && typeof h.entries === "function" &&
    (typeof FileSystemDirectoryHandle === "undefined" || h instanceof FileSystemDirectoryHandle);
  const ID = /^[A-Za-z0-9-]{1,64}$/;
  const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

  function cleanSchedule(raw, d) {
    const sch = raw && typeof raw === "object" ? raw : {};
    const kind = SCHEDULES.has(sch.kind) ? sch.kind : d.kind;
    let times = (Array.isArray(sch.times) ? sch.times : [])
      .filter(t => t && Number.isInteger(t.hour) && Number.isInteger(t.minute) && t.hour >= 0 && t.hour <= 23 && t.minute >= 0 && t.minute <= 59)
      .map(t => ({ hour: t.hour, minute: t.minute }));
    if (!times.length && Number.isInteger(sch.hour)) times = [{ hour: int(sch.hour, 0, 23, 13), minute: int(sch.minute, 0, 59, 0) }];
    if (!times.length) times = d.times.map(t => ({ ...t }));
    const seen = new Set();
    times = times.filter(t => { const k = t.hour * 60 + t.minute; if (seen.has(k)) return false; seen.add(k); return true; })
      .sort((a, b) => a.hour * 60 + a.minute - (b.hour * 60 + b.minute)).slice(0, 6);
    let days = (Array.isArray(sch.days) ? sch.days : []).filter(x => Number.isInteger(x) && x >= 0 && x <= 6);
    days = [...new Set(days)].sort();
    if (!days.length) days = [0, 1, 2, 3, 4, 5, 6];
    // When this schedule was set: scheduled times before it are never "missed".
    const since = typeof sch.since === "string" && !Number.isNaN(Date.parse(sch.since)) ? new Date(sch.since).toISOString() : null;
    return { kind, times, days, since };
  }

  const DEFAULT_SCHEDULE = { kind: "daily", times: [{ hour: 13, minute: 0 }], days: [0, 1, 2, 3, 4, 5, 6] };

  /// One dashboard (a backup job). `names` and `ids` are shared across all
  /// dashboards so no two folders ever back up into the same OneDrive folder.
  function cleanDashboard(raw, index, names, ids) {
    const x = raw && typeof raw === "object" ? raw : {};
    const id = ID.test(str(x.id)) && !ids.has(x.id) ? x.id : `dash-${index + 1}-${Math.random().toString(36).slice(2, 8)}`;
    ids.add(id);
    const sources = [];
    for (const src of Array.isArray(x.sources) ? x.sources.slice(0, 50) : []) {
      if (!src || typeof src !== "object" || !ID.test(str(src.id)) || ids.has(src.id)) continue;
      ids.add(src.id);
      const base = safeName(str(src.backupName, 255), "Folder");
      let backupName = base, n = 2;
      while (names.has(backupName.toLowerCase())) backupName = `${base} ${n++}`;
      names.add(backupName.toLowerCase());
      sources.push({ id: src.id, name: str(src.name, 255) || backupName, backupName, enabled: bool(src.enabled, true),
                     handle: isDirHandle(src.handle) ? src.handle : null });
    }
    return {
      id,
      name: str(x.name, 60).trim() || `Backup ${index + 1}`,
      sources,
      oneDrive: isDirHandle(x.oneDrive) ? x.oneDrive : null,
      backupFolderName: safeName(str(x.backupFolderName, 255), "Mac Backup"),
      computerName: safeName(str(x.computerName, 255), "My Mac"),
      deletionPolicy: x.deletionPolicy === "mirror" ? "mirror" : "keep",
      excludes: Array.isArray(x.excludes) ? x.excludes.filter(e => typeof e === "string").slice(0, 200).map(e => e.slice(0, 200)) : DEFAULT_EXCLUDES.slice(),
      skipHidden: bool(x.skipHidden, false),
      schedule: cleanSchedule(x.schedule, DEFAULT_SCHEDULE),
    };
  }

  /// The whole stored state: dashboards plus settings shared by all of them.
  /// A single-job store from earlier versions ({sources, oneDrive, ...}) becomes dashboard 1.
  /// "mac" or "windows", from the browser's own report of its platform.
  function detectOS(nav) {
    const p = (nav && (nav.userAgentData?.platform || nav.platform || nav.userAgent)) || "";
    return /win/i.test(p) ? "windows" : "mac";
  }

  function cleanApp(raw, newID, detectedOS = "mac") {
    const r = raw && typeof raw === "object" ? raw : {};
    const legacy = !Array.isArray(r.dashboards) && (Array.isArray(r.sources) || r.oneDrive || r.schedule);
    const list = Array.isArray(r.dashboards) ? r.dashboards.slice(0, 20) : legacy ? [{ ...r, name: "My backup" }] : [];
    const names = new Set(), ids = new Set();
    const dashboards = list.map((d, i) => cleanDashboard(d, i, names, ids));
    if (!dashboards.length) dashboards.push(cleanDashboard({ name: "My backup" }, 0, names, ids));
    const g = r.general && typeof r.general === "object" ? r.general : r;
    return {
      version: 2,
      installID: UUID.test(str(r.installID)) ? r.installID : newID,
      general: { keepAwake: bool(g.keepAwake, true), rememberFolders: bool(g.rememberFolders, true), keepFileNames: bool(g.keepFileNames, true),
                 os: g.os === "windows" || g.os === "mac" ? g.os : detectedOS },
      dashboards,
      activeId: dashboards.some(d => d.id === r.activeId) ? r.activeId : dashboards[0].id,
    };
  }

  /// History per dashboard: { dashboardId: [runs] }. An old flat list belongs to `firstId`.
  function cleanHistoryMap(raw, dashboardIds, firstId) {
    const out = {};
    for (const id of dashboardIds) out[id] = [];
    if (Array.isArray(raw)) { out[firstId] = cleanHistory(raw); return out; }
    if (raw && typeof raw === "object") for (const id of dashboardIds) out[id] = cleanHistory(raw[id]);
    return out;
  }

  function cleanSettings(raw, defaults) {
    const d = defaults;
    if (!raw || typeof raw !== "object") return d;
    const sources = [];
    const names = new Set();
    for (const x of Array.isArray(raw.sources) ? raw.sources.slice(0, 50) : []) {
      if (!x || typeof x !== "object" || !ID.test(str(x.id))) continue;
      let backupName = safeName(str(x.backupName, 255), "Folder");
      while (names.has(backupName.toLowerCase())) backupName += " 2";
      names.add(backupName.toLowerCase());
      sources.push({ id: x.id, name: str(x.name, 255) || backupName, backupName, enabled: bool(x.enabled, true),
                     handle: isDirHandle(x.handle) ? x.handle : null });
    }
    const sch = raw.schedule && typeof raw.schedule === "object" ? raw.schedule : {};
    return {
      sources,
      oneDrive: isDirHandle(raw.oneDrive) ? raw.oneDrive : null,
      backupFolderName: safeName(str(raw.backupFolderName, 255), "Mac Backup"),
      computerName: safeName(str(raw.computerName, 255), "My Mac"),
      deletionPolicy: raw.deletionPolicy === "mirror" ? "mirror" : "keep",
      excludes: Array.isArray(raw.excludes) ? raw.excludes.filter(x => typeof x === "string").slice(0, 200).map(x => x.slice(0, 200)) : d.excludes,
      skipHidden: bool(raw.skipHidden, false),
      schedule: { kind: SCHEDULES.has(sch.kind) ? sch.kind : d.schedule.kind,
                  hour: int(sch.hour, 0, 23, d.schedule.hour), minute: int(sch.minute, 0, 59, d.schedule.minute) },
      keepAwake: bool(raw.keepAwake, true),
      rememberFolders: bool(raw.rememberFolders, true),
      keepFileNames: bool(raw.keepFileNames, true),
      installID: UUID.test(str(raw.installID)) ? raw.installID : d.installID,
    };
  }

  function cleanReport(r) {
    if (!r || typeof r !== "object" || !OUTCOMES.has(r.outcome)) return null;
    const started = iso(r.started), finished = iso(r.finished);
    if (!started || !finished || !ID.test(str(r.id))) return null;
    const sources = (Array.isArray(r.sources) ? r.sources.slice(0, 50) : []).filter(x => x && typeof x === "object").map(x => ({
      name: str(x.name, 255), path: str(x.path, 255), filesSeen: num(x.filesSeen), copied: num(x.copied), unchanged: num(x.unchanged),
      skipped: num(x.skipped), failed: num(x.failed), deleted: num(x.deleted), bytesCopied: num(x.bytesCopied),
      unreadable: x.unreadable === true, incomplete: x.incomplete === true, note: str(x.note, 1000) || null,
    }));
    const issues = (Array.isArray(r.issues) ? r.issues.slice(0, ISSUE_LIMIT) : [])
      .filter(i => i && KINDS.has(i.kind)).map(i => ({ kind: i.kind, path: str(i.path, 2048), reason: str(i.reason, 1000) }));
    return {
      id: r.id, started, finished, outcome: r.outcome, sources, issues, issueCount: num(r.issueCount),
      message: str(r.message, 2000) || null, removed: (Array.isArray(r.removed) ? r.removed.slice(0, ISSUE_LIMIT) : []).filter(x => typeof x === "string").map(x => x.slice(0, 2048)),
      namesHidden: r.namesHidden === true, selection: r.selection === true,
      otherOwner: str(r.otherOwner, 255) || undefined, trigger: ["scheduled", "manual", "queued"].includes(r.trigger) ? r.trigger : undefined,
    };
  }

  const cleanHistory = list => (Array.isArray(list) ? list.slice(0, 100).map(cleanReport).filter(Boolean) : []);

  /// For "Keep file names in history" off: keep the top folder and the reason only.
  function withoutFileNames(r) {
    const top = p => (p.split("/")[0] || "") + "/…";
    return { ...r, issues: r.issues.map(i => ({ ...i, path: top(i.path) })), removed: [],
             sources: r.sources.map(x => ({ ...x })), namesHidden: true };
  }

  function logText(r) {
    const lines = ["OneDrive Backup log", `Started:  ${r.started}`, `Finished: ${r.finished}`, `Outcome:  ${r.outcome}`];
    if (r.message) lines.push(`Note:     ${r.message}`);
    lines.push("");
    for (const s of r.sources) {
      lines.push(`${s.name}`);
      lines.push(`  seen ${s.filesSeen}, copied ${s.copied}, unchanged ${s.unchanged}, skipped ${s.skipped}, failed ${s.failed}, removed ${s.deleted}, bytes copied ${s.bytesCopied}`);
      if (s.note) lines.push(`  ${s.note}`);
    }
    if (r.removed && r.removed.length) {
      lines.push("", `Removed from the backup because they were deleted on this computer (first ${r.removed.length}):`);
      r.removed.forEach(p => lines.push(`  ${p}`));
    }
    if (r.issues.length) {
      lines.push("", `Issues (${r.issueCount} total, first ${r.issues.length} listed):`);
      r.issues.forEach(i => lines.push(`  [${i.kind}] ${i.path}: ${i.reason}`));
    }
    return lines.join("\n") + "\n";
  }

  return { DEFAULT_EXCLUDES, DEFAULT_FOLDERS, OWNER_FILE, LEGACY_OWNER_FILE, nameProblem, pathProblem, safeName, isSharedLibraryName, isOneDriveFolderName,
           makeExcluder, matchKey, nextRun, isDue, runBackup, checkOwner, claimOwner, copyTree, freeName, logText, describe,
           cleanSettings, cleanHistory, cleanReport, withoutFileNames, OUTCOMES,
           cleanApp, cleanDashboard, cleanSchedule, cleanHistoryMap, scheduleTimes, DEFAULT_SCHEDULE, detectOS, WINDOWS_EXCLUDES,
           lastFullBackup, dueDashboards, nextFreeTime, scheduleBase, scheduleStatus };
})();
