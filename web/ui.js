// ---- OneDrive Backup: the page ----
"use strict";

(() => {
  const $ = sel => document.querySelector(sel);
  const esc = v => String(v ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const fmtBytes = n => {
    if (!n) return "0 bytes";
    const u = ["bytes", "KB", "MB", "GB", "TB"];
    let i = 0, v = n;
    while (v >= 1000 && i < u.length - 1) { v /= 1000; i++; }
    return `${v < 10 && i ? v.toFixed(1) : Math.round(v)} ${u[i]}`;
  };
  const fmtNum = n => (n ?? 0).toLocaleString();
  const fmtDur = s => {
    s = Math.max(1, Math.round(s));
    if (s < 60) return `${s} s`;
    if (s < 3600) return `${Math.floor(s / 60)} min ${s % 60 ? (s % 60) + " s" : ""}`.trim();
    return `${Math.floor(s / 3600)} hr ${Math.round((s % 3600) / 60)} min`;
  };
  const fmtWhen = value => {
    const d = new Date(value), now = new Date();
    const time = d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
    const day = x => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
    const diff = Math.round((day(d) - day(now)) / 86400e3);
    if (diff === 0) return `Today at ${time}`;
    if (diff === -1) return `Yesterday at ${time}`;
    if (diff === 1) return `Tomorrow at ${time}`;
    return `${d.toLocaleDateString([], { weekday: diff > 1 && diff < 7 ? "long" : undefined, day: "numeric", month: "short" })} at ${time}`;
  };
  const lowerFirst = t => t.replace(/^./, c => c.toLowerCase());
  const pad = n => String(Number(n) | 0).padStart(2, "0");
  const DAY_NAMES = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

  // ---- Storage: IndexedDB keeps dashboards, folder handles, and history ----
  const DB_NAME = "onedrive-backup";
  const OLD_DB_NAME = "kosha-web"; // this page's earlier storage name
  const DB = {
    db: null,
    open(name = DB_NAME) {
      return new Promise((res, rej) => {
        const r = indexedDB.open(name, 1);
        r.onupgradeneeded = () => r.result.createObjectStore("kv");
        r.onsuccess = () => { this.db = r.result; res(); };
        r.onerror = () => rej(r.error);
      });
    },
    req(mode, fn) {
      return new Promise((res, rej) => {
        const t = this.db.transaction("kv", mode);
        const r = fn(t.objectStore("kv"));
        t.oncomplete = () => res(r && r.result);
        t.onerror = () => rej(t.error);
      });
    },
    get(key) { return this.req("readonly", kv => kv.get(key)); },
    set(key, value) { return this.req("readwrite", kv => kv.put(value, key)); },
    del(key) { return this.req("readwrite", kv => kv.delete(key)); },
  };

  /// Copies what the earlier storage name held into the current one, once, then removes the old one.
  async function moveOldStorage() {
    const current = DB.db;
    const found = {};
    try {
      await DB.open(OLD_DB_NAME);
      for (const key of ["app", "history2", "settings", "history", "alive"]) {
        const v = await DB.get(key);
        if (v !== undefined) found[key] = v;
      }
      DB.db.close();
    } catch { /* nothing to move */ }
    DB.db = current;
    for (const [k, v] of Object.entries(found)) await DB.set(k, v);
    indexedDB.deleteDatabase(OLD_DB_NAME);
  }

  // ---- Mac or Windows: the words and defaults that differ ----
  const TERMS = {
    mac: {
      label: "Mac", computer: "Mac", thisComputer: "this Mac", files: "Finder", multi: "⌘-click",
      home: "your home folder (⇧⌘H in Finder)", videosLabel: "Movies",
      defFolder: "Mac Backup", defComputer: "My Mac", placeholder: "for example GDLT564",
      odHint: "Pick OneDrive-&lt;your organisation&gt;. In the dialog press ⇧⌘G, type ~/Library/CloudStorage and press Return.",
      macApp: true,
    },
    windows: {
      label: "Windows", computer: "PC", thisComputer: "this PC", files: "File Explorer", multi: "Ctrl-click",
      home: "your user folder (type %UserProfile% in File Explorer's address bar)", videosLabel: "Videos",
      defFolder: "PC Backup", defComputer: "My PC", placeholder: "for example DESKTOP-4K2Q7",
      odHint: "Pick “OneDrive - &lt;your organisation&gt;”. In the dialog, type %UserProfile% in the address bar and press Enter; it's usually C:\\Users\\&lt;you&gt;\\OneDrive - &lt;organisation&gt;.",
      macApp: false,
    },
  };
  const T = () => TERMS[app.data?.general?.os] || TERMS.mac;
  const fallbacks = () => ({ fallbackFolder: T().defFolder, fallbackComputer: T().defComputer });

  /// Switch Mac/Windows. Dashboards still on the other system's default names
  /// take this system's defaults; Windows housekeeping files are left out.
  async function setOS(os) {
    const from = T(), to = TERMS[os];
    if (!to || to === from) return;
    app.data.general.os = os;
    const kept = [];
    for (const d of dashes()) {
      // A dashboard that has backed up keeps its names: changing them would
      // start a full new copy somewhere else in OneDrive.
      if (historyOf(d.id).length) {
        if (d.backupFolderName === from.defFolder || d.computerName === from.defComputer) kept.push(d.name);
      } else {
        if (d.backupFolderName === from.defFolder) d.backupFolderName = to.defFolder;
        if (d.computerName === from.defComputer) d.computerName = to.defComputer;
      }
      if (os === "windows") for (const x of Engine.WINDOWS_EXCLUDES) if (!d.excludes.includes(x)) d.excludes.push(x);
    }
    await save();
    app.notice = `Set up for ${to.label}. Instructions now use ${to.files}, and new dashboards default to “${to.defFolder}”.` +
      (kept.length ? ` ${kept.map(n => `"${n}"`).join(", ")} kept ${kept.length === 1 ? "its" : "their"} folder names, because ${kept.length === 1 ? "it has" : "they have"} backed up there already.` : "");
    render();
  }

  /// An outcome safe to use as a CSS class: only the four known values.
  const oc = o => (Engine.OUTCOMES.has(o) ? o : "");

  const app = {
    data: null,          // { installID, general, dashboards, activeId }
    history: {},         // dashboardId -> [runs], newest first
    perms: new Map(),    // "od:<dashId>" or source id -> "granted" | "prompt" | "denied"
    view: "home",        // "home" | "dash" | "general"
    page: "overview",    // inside a dashboard: overview | folders | history | settings
    running: null,       // { dashId, trigger, only }
    queue: [],           // waiting runs, same shape
    progress: null,
    abort: null,
    notice: null,
    speed: 0,
    samples: [],
    selectedRun: {},
    selected: new Set(), // folder ids ticked on the Folders page
    restoring: false,
  };

  const dashes = () => app.data.dashboards;
  const dash = id => dashes().find(d => d.id === (id ?? app.data.activeId)) || dashes()[0];
  const historyOf = id => app.history[id] || (app.history[id] = []);
  const lastReport = id => historyOf(id)[0];
  const lastGood = id => historyOf(id).find(r => r.outcome === "success" || r.outcome === "partial");
  /// For the schedule: the last full backup ("Back Up Selected" runs don't count).
  const lastFull = id => Engine.lastFullBackup(historyOf(id));
  const isRunning = id => app.running?.dashId === id;
  const isQueued = id => app.queue.some(q => q.dashId === id);
  /// Every schedule change restarts its count from now: a time that already passed today waits for its next turn.
  const setSchedule = (d, changes) => {
    d.schedule = Engine.cleanSchedule({ ...d.schedule, ...changes, since: new Date().toISOString() }, Engine.DEFAULT_SCHEDULE);
  };
  const statusOf = d => Engine.scheduleStatus(d, historyOf(d.id), new Date(), { needsAccess: needsAccess(d), busy: isRunning(d.id) || isQueued(d.id) });
  const statusLine = d => {
    const st = statusOf(d);
    return st.text ? `<div class="sched ${esc(st.state)}" data-sched="${esc(d.id)}">${esc(st.text)}</div>` : "";
  };

  const settingsFor = d => ({ ...d, installID: app.data.installID, ...fallbacks(),
                              macAppHint: T().macApp, longPathHint: app.data.general.os === "windows" });

  /// With "Remember folders" off, folder handles stay in this tab's memory only:
  /// other local pages (which share Chrome's file:// storage) never see them.
  const save = () => {
    const g = app.data.general;
    const stored = g.rememberFolders ? app.data : {
      ...app.data,
      dashboards: dashes().map(d => ({ ...d, oneDrive: null, sources: d.sources.map(x => ({ ...x, handle: null })) })),
    };
    return DB.set("app", stored).catch(e => setNotice(`Could not save settings: ${e.message}`));
  };
  const saveHistory = () => {
    const out = {};
    for (const d of dashes()) out[d.id] = historyOf(d.id).slice(0, 100);
    return DB.set("history2", out);
  };
  function setNotice(text) { app.notice = text; render(); }

  // ---- Permissions ----
  async function queryPerm(handle, mode) {
    try { return await handle.queryPermission({ mode }); } catch { return "denied"; }
  }
  async function refreshPerms() {
    for (const d of dashes()) {
      if (d.oneDrive) app.perms.set(`od:${d.id}`, await queryPerm(d.oneDrive, "readwrite"));
      for (const src of d.sources) app.perms.set(src.id, src.handle ? await queryPerm(src.handle, "read") : "denied");
    }
  }
  const needsAccess = d => (d.oneDrive && app.perms.get(`od:${d.id}`) !== "granted") ||
    d.sources.some(src => src.enabled && app.perms.get(src.id) !== "granted");
  const anyNeedsAccess = () => dashes().some(d => (d.oneDrive || d.sources.length) && needsAccess(d));

  /// Must run inside a click: Chrome only shows permission prompts after a user action.
  async function requestAccess(list = dashes()) {
    const ask = async (key, handle, mode) => {
      if (app.perms.get(key) === "granted") return;
      try { app.perms.set(key, await handle.requestPermission({ mode })); } catch { app.perms.set(key, "prompt"); }
    };
    for (const d of list) {
      if (d.oneDrive) await ask(`od:${d.id}`, d.oneDrive, "readwrite");
      for (const src of d.sources.filter(x => x.enabled && x.handle)) await ask(src.id, src.handle, "read");
    }
    render();
    if (list.some(needsAccess)) {
      setNotice(`Some folders still need access. Use the Allow button next to each one under Folders. If Chrome won't re-open Desktop, Documents or Downloads, remove it and drag it in from ${T().files} again.`);
    }
  }

  // ---- Dashboards ----
  async function newDashboard() {
    const base = dash();
    const n = dashes().length + 1;
    const d = Engine.cleanDashboard({
      id: crypto.randomUUID(), name: `Backup ${n}`, oneDrive: base?.oneDrive || null,
      backupFolderName: base?.backupFolderName, computerName: base?.computerName,
    }, n - 1, new Set(), new Set(dashes().flatMap(x => [x.id, ...x.sources.map(s => s.id)])));
    if (base?.oneDrive) app.perms.set(`od:${d.id}`, app.perms.get(`od:${base.id}`) || "prompt");
    setSchedule(d, {});
    dashes().push(d);
    app.data.activeId = d.id;
    app.history[d.id] = [];
    app.view = "dash";
    app.page = "settings";
    app.selected.clear();
    await save();
    app.notice = "New dashboard. Give it a name and a schedule here, then add its folders under Folders.";
    render();
    $("#f-name")?.focus();
  }

  async function deleteDashboard(id) {
    const d = dash(id);
    if (dashes().length === 1) { setNotice("Keep at least one dashboard. Remove its folders instead."); return; }
    if (isRunning(id) || isQueued(id)) { setNotice("Wait for this dashboard's backup to finish first."); return; }
    if (!confirm(`Delete the dashboard "${d.name}" and its history? Its backup in OneDrive is not touched.`)) return;
    app.data.dashboards = dashes().filter(x => x.id !== id);
    delete app.history[id];
    app.data.activeId = dashes()[0].id;
    app.view = "home";
    await save();
    await saveHistory();
    render();
  }

  function openDash(id, page = "overview") {
    app.data.activeId = id;
    app.view = "dash";
    app.page = page;
    app.selected.clear();
    save();
    render();
  }

  // ---- Folders ----
  const takenBackupNames = () => new Set(dashes().flatMap(d => d.sources.map(s => s.backupName.toLowerCase())));

  async function addSourceHandle(handle) {
    const d = dash();
    // A folder listed from an earlier visit without its handle ("Remember folders" off): reattach it.
    const waiting = d.sources.find(x => !x.handle && x.name.toLowerCase() === handle.name.toLowerCase());
    if (waiting) {
      waiting.handle = handle;
      app.perms.set(waiting.id, await queryPerm(handle, "read"));
      return `${handle.name} is back`;
    }
    for (const other of dashes()) {
      for (const src of other.sources) {
        if (src.handle && await src.handle.isSameEntry(handle).catch(() => false)) {
          return other.id === d.id ? `${handle.name} is already in this dashboard` : `${handle.name} is already in the dashboard "${other.name}"`;
        }
      }
    }
    if (Engine.isSharedLibraryName(handle.name) || Engine.isOneDriveFolderName(handle.name)) {
      return `${handle.name} is a OneDrive folder; OneDrive syncs it already`;
    }
    const taken = takenBackupNames();
    const base = Engine.safeName(handle.name, "Folder");
    let backupName = base, n = 2;
    while (taken.has(backupName.toLowerCase())) backupName = `${base} ${n++}`;
    const id = crypto.randomUUID();
    d.sources.push({ id, name: handle.name, backupName, enabled: true, handle });
    app.perms.set(id, await queryPerm(handle, "read"));
    return null;
  }

  async function addHandles(handles) {
    const problems = [];
    let added = 0;
    for (const h of handles) {
      const p = await addSourceHandle(h);
      if (p) problems.push(p); else added++;
    }
    await save();
    app.notice = problems.length ? `${added ? `Added ${added}. ` : ""}${problems.join("; ")}.` : null;
    render();
  }

  async function pickSource(startIn = "documents") {
    try {
      const h = await window.showDirectoryPicker({ id: `odb-source-${startIn}`, mode: "read", startIn });
      await addHandles([h]);
    } catch (e) {
      if (e.name !== "AbortError") setNotice(`Could not add the folder: ${Engine.describe(e)}`);
    }
  }

  async function pickOneDrive() {
    const d = dash();
    try {
      const h = await window.showDirectoryPicker({ id: "odb-onedrive", mode: "readwrite" });
      if (Engine.isSharedLibraryName(h.name)) {
        setNotice(`"${h.name}" is a shared SharePoint library that colleagues can open. Pick your own OneDrive folder, the one named OneDrive-<your organisation>.`);
        return;
      }
      if (!Engine.isOneDriveFolderName(h.name) &&
          !confirm(`"${h.name}" does not look like a OneDrive folder. Nothing copied there is uploaded unless OneDrive syncs it. Use it anyway?`)) return;
      d.oneDrive = h;
      app.perms.set(`od:${d.id}`, await queryPerm(h, "readwrite"));
      await save();
      app.notice = null;
      render();
    } catch (e) {
      if (e.name !== "AbortError") setNotice(`Could not use that folder: ${Engine.describe(e)}`);
    }
  }

  async function bulk(action, target) {
    const d = dash();
    const picked = d.sources.filter(s => app.selected.has(s.id));
    if (!picked.length) return;
    if (action === "on" || action === "off") picked.forEach(s => { s.enabled = action === "on"; });
    if (action === "remove") {
      if (!confirm(`Stop backing up ${picked.length === 1 ? picked[0].name : `${picked.length} folders`}? What is already in OneDrive stays.`)) return;
      d.sources = d.sources.filter(s => !app.selected.has(s.id));
    }
    if (action === "move") {
      const to = dash(target);
      if (!to || to.id === d.id) return;
      if (isRunning(d.id) || isRunning(to.id)) { setNotice("Wait for the running backup to finish before moving folders."); return; }
      d.sources = d.sources.filter(s => !app.selected.has(s.id));
      to.sources.push(...picked);
      app.notice = `Moved ${picked.length === 1 ? picked[0].name : `${picked.length} folders`} to "${to.name}". Their OneDrive folder stays the same.`;
    }
    if (action === "backup") {
      app.selected.clear();
      startBackup(d.id, "manual", picked.map(s => s.id));
      return;
    }
    app.selected.clear();
    await save();
    render();
  }

  // ---- Backup, one dashboard at a time ----
  let wakeLock = null;
  async function holdAwake(on) {
    try {
      if (on && app.data.general.keepAwake && "wakeLock" in navigator && document.visibilityState === "visible") {
        wakeLock = await navigator.wakeLock.request("screen");
      } else if (!on && wakeLock) { await wakeLock.release(); wakeLock = null; }
    } catch { /* not allowed here: fine */ }
  }

  async function startBackup(dashId, trigger = "manual", only = null) {
    const d = dash(dashId);
    if (!d) return;
    if (trigger === "manual") await requestAccess([d]);
    if (app.running) {
      if (!isRunning(dashId) && !isQueued(dashId)) app.queue.push({ dashId, trigger, only });
      trigger === "manual" ? render() : renderBackground();
      return;
    }
    app.running = { dashId, trigger, only };
    app.progress = { phase: "preparing" };
    app.samples = [];
    app.speed = 0;
    app.abort = new AbortController();
    trigger === "manual" ? render() : renderBackground();
    holdAwake(true);
    // "Back Up Selected": the same dashboard with only the ticked folders switched on, not saved.
    const settings = settingsFor(only ? { ...d, sources: d.sources.map(s => ({ ...s, enabled: only.includes(s.id) })) } : d);
    let report;
    try {
      report = await Engine.runBackup(settings, {
        signal: app.abort.signal,
        onProgress: p => { app.progress = p; scheduleProgressPaint(); },
        canRead: async src => (await queryPerm(src.handle, "read")) === "granted",
      });
    } catch (e) {
      report = { id: crypto.randomUUID(), started: new Date().toISOString(), finished: new Date().toISOString(), outcome: "failed",
                 sources: [], issues: [], issueCount: 0, removed: [], message: `Unexpected error: ${Engine.describe(e)}` };
    }
    report.trigger = trigger;
    if (only) report.selection = true;
    if (!app.data.general.keepFileNames) report = Engine.withoutFileNames(report);
    app.running = null;
    app.abort = null;
    holdAwake(false);
    if (dash(dashId)) {
      historyOf(dashId).unshift(report);
      app.selectedRun[dashId] = report.id;
      await saveHistory();
      if (report.outcome === "failed" && app.data.activeId === dashId) app.notice = `${d.name}: ${report.message}`;
      notifyDone(d, report, trigger);
    }
    trigger === "manual" && !app.queue.length ? render() : renderBackground();
    const next = app.queue.shift();
    if (next) startBackup(next.dashId, next.trigger === "manual" ? "queued" : next.trigger, next.only);
  }

  function stopBackup(dashId) {
    if (isRunning(dashId)) app.abort?.abort();
    else { app.queue = app.queue.filter(q => q.dashId !== dashId); render(); }
  }

  function notifyDone(d, r, trigger) {
    const copied = r.sources.reduce((a, s) => a + s.copied, 0);
    document.title = `${BRAND.title} · ${outcomeTitle(r.outcome)}`;
    if (trigger === "manual" || !("Notification" in window) || Notification.permission !== "granted") return;
    if (r.outcome === "success" && copied === 0) return;
    try { new Notification(`${BRAND.short} · ${d.name}: ${outcomeTitle(r.outcome)}`, { body: r.message || `${fmtNum(copied)} files copied to OneDrive.` }); } catch {}
  }

  let paintQueued = false;
  function scheduleProgressPaint() {
    if (paintQueued) return;
    paintQueued = true;
    requestAnimationFrame(() => {
      paintQueued = false;
      const now = performance.now();
      app.samples.push([now, app.progress.bytesCopied || 0]);
      app.samples = app.samples.filter(([t]) => now - t < 5000);
      const [t0, b0] = app.samples[0];
      if (now - t0 > 500) app.speed = ((app.progress.bytesCopied || 0) - b0) / ((now - t0) / 1000);
      paintProgress();
    });
  }

  // ---- Schedule: runs while this tab is open ----
  // A heartbeat each minute shows later whether the tab was closed or put to
  // sleep by Chrome (Memory Saver / Energy Saver), so missed backups are not silent.
  const beat = () => DB.set("alive", Date.now()).catch(() => {});
  const scheduled = () => dashes().some(d => d.schedule.kind !== "manual" && historyOf(d.id).length);

  async function sleepCheck() {
    const last = await DB.get("alive").catch(() => null);
    if (!last || !scheduled()) return;
    if (document.wasDiscarded) {
      app.notice = `Chrome put this tab to sleep at ${lowerFirst(fmtWhen(last))} to save memory, so scheduled backups did not run. To prevent it, add this page under Chrome Settings › Performance › "Always keep these sites active", or keep the tab in its own window.`;
    } else if (Date.now() - last > 2 * 3600e3) {
      app.notice = `OneDrive Backup was not running from ${fmtWhen(last)} until now (tab closed, ${T().computer} off, or Chrome put the tab to sleep). Backups only run while this tab is open.`;
    }
  }

  async function tick() {
    beat();
    await refreshPerms();
    const due = Engine.dueDashboards(dashes(), historyOf, new Date(), id => isRunning(id) || isQueued(id));
    const blocked = [];
    for (const id of due) {
      const d = dash(id);
      if (needsAccess(d)) blocked.push(d.name);
      else startBackup(d.id, "scheduled");
    }
    for (const el of document.querySelectorAll("[data-sched]")) {
      const d = dash(el.dataset.sched);
      if (!d) continue;
      const st = statusOf(d);
      el.textContent = st.text;
      el.className = `sched ${st.state}`;
    }
    if (blocked.length) {
      app.notice = `A scheduled backup is due for ${blocked.map(n => `"${n}"`).join(", ")}, but Chrome needs you to allow access to the folders again. Click Allow Access.`;
      renderBackground();
    }
  }

  // ---- Restore ----
  async function restore() {
    if (app.restoring) return;
    const d = dash();
    try {
      const from = await window.showDirectoryPicker({ id: "odb-restore-from", mode: "read", startIn: d.oneDrive || "documents" });
      setNotice(`Now pick where to put "${from.name}". Chrome won't let you pick Desktop, Documents or Downloads themselves, so pick or create a folder inside one of them.`);
      const to = await window.showDirectoryPicker({ id: "odb-restore-to", mode: "readwrite", startIn: "desktop" });
      app.restoring = true;
      const name = await Engine.freeName(to, from.name);
      setNotice(`Restoring "${from.name}" into ${to.name}/${name}… Online-only files download first, so big folders take a while.`);
      const target = await to.getDirectoryHandle(name, { create: true });
      const res = await Engine.copyTree(from, target, rel => { const el = $("#restore-status"); if (el) el.textContent = rel; });
      app.restoring = false;
      setNotice(res.failed.length
        ? `Restored ${fmtNum(res.copied)} files into ${to.name}/${name}. Not restored: ${res.failed.slice(0, 5).join("; ")}${res.failed.length > 5 ? "…" : ""}`
        : `Restored ${fmtNum(res.copied)} files into ${to.name}/${name}. Your existing files were not touched.`);
    } catch (e) {
      app.restoring = false;
      if (e.name === "AbortError") setNotice(null);
      else setNotice(`Restore stopped: ${Engine.describe(e)}`);
    }
  }

  async function takeOver(dashId) {
    const d = dash(dashId);
    try {
      const mac = Engine.safeName(d.computerName, T().defComputer);
      const root = await (await d.oneDrive.getDirectoryHandle(Engine.safeName(d.backupFolderName, T().defFolder), { create: true }))
        .getDirectoryHandle(mac, { create: true });
      await Engine.claimOwner(root, app.data.installID, mac);
      startBackup(d.id, "manual");
    } catch (e) { setNotice(`Could not take over the folder: ${Engine.describe(e)}`); }
  }

  function downloadLog(d, r) {
    const blob = new Blob([(BRAND.logHeader ? BRAND.logHeader + "\n" : "") + `Dashboard: ${d.name}\n` + Engine.logText(r)], { type: "text/plain" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `${BRAND.file}-${Engine.safeName(d.name, "backup").replace(/\s+/g, "-")}-${r.started.slice(0, 19).replace(/[:T]/g, "-")}.log`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }

  // ---- Wording ----
  const outcomeTitle = o => ({ success: "Backed up", partial: "Backed up with problems", failed: "Backup failed", cancelled: "Stopped" })[o] || "";
  const outcomeIcon = o => ({ success: "✓", partial: "!", failed: "✕", cancelled: "‖" })[o] || "";
  const sum = (r, k) => r.sources.reduce((a, s) => a + (s[k] || 0), 0);
  const destLabel = d => d.oneDrive
    ? `${esc(d.oneDrive.name)} <span class="dim">› ${esc(Engine.safeName(d.backupFolderName, T().defFolder))} › ${esc(Engine.safeName(d.computerName, T().defComputer))}</span>`
    : `<span class="dim">No OneDrive folder chosen</span>`;

  function scheduleText(sch) {
    if (sch.kind === "manual") return "Only when you click Back Up Now";
    if (sch.kind === "hourly") return "Every hour";
    if (sch.kind === "every6Hours") return "Every 6 hours";
    const times = Engine.scheduleTimes(sch).map(t => new Date(2000, 0, 1, t.hour, t.minute).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }));
    const days = sch.days?.length === 7 || !sch.days?.length ? "Every day"
      : sch.days.join() === "1,2,3,4,5" ? "Weekdays"
      : sch.days.join() === "0,6" ? "Weekends"
      : sch.days.map(x => DAY_NAMES[x]).join(", ");
    return `${days} at ${times.join(", ")}`;
  }

  function headline(d) {
    if (isRunning(d.id)) {
      return ({ preparing: "Getting ready…", scanning: "Looking for changes…", copying: "Backing up…", cleaning: "Tidying the backup…", finishing: "Finishing…" })[app.progress?.phase] || "Backing up…";
    }
    if (isQueued(d.id)) return "Waiting for another dashboard to finish…";
    const last = lastReport(d.id);
    if (!last) return "Not backed up yet";
    if (last.outcome === "failed") return "Last backup failed";
    if (last.outcome === "cancelled") { const g = lastGood(d.id); return g ? `Last backup: ${fmtWhen(g.finished)}` : "Backup stopped"; }
    return `Last backup: ${fmtWhen(last.finished)}`;
  }

  function nextText(d) {
    const base = Engine.scheduleBase(d, historyOf(d.id));
    const next = base && Engine.nextRun(d.schedule, base);
    return next ? fmtWhen(Math.max(next, Date.now())) : null;
  }

  function subline(d) {
    if (isRunning(d.id)) {
      return app.progress?.phase === "scanning"
        ? "Comparing your folders with the backup. Unchanged files are skipped."
        : "Copying into your OneDrive folder. The OneDrive app uploads in the background.";
    }
    if (!historyOf(d.id).length && !(d.oneDrive && d.sources.length)) return "Add folders and choose the OneDrive folder. Then click Back Up Now, or let the schedule start it while this tab is open.";
    const last = lastReport(d.id);
    const parts = [];
    if (last?.outcome === "failed" && last.message) parts.push(last.message);
    const next = nextText(d);
    parts.push(next ? `Next backup ${lowerFirst(next)} (${lowerFirst(scheduleText(d.schedule))}), if this tab is open.` : "Backups run when you click Back Up Now.");
    return parts.join(" ");
  }

  function progressHTML() {
    const p = app.progress;
    if (!p) return "";
    let frac = null;
    if (["copying", "cleaning", "finishing"].includes(p.phase)) {
      frac = p.bytesToCopy > 0 ? Math.min(1, p.bytesCopied / p.bytesToCopy) : p.filesToCopy > 0 ? Math.min(1, p.filesCopied / p.filesToCopy) : 1;
    }
    let detail = "";
    if (p.phase === "scanning") detail = `${fmtNum(p.filesScanned)} files checked`;
    if (p.phase === "copying") detail = `${fmtNum(p.filesCopied)} of ${fmtNum(p.filesToCopy)} files · ${fmtBytes(p.bytesCopied)} of ${fmtBytes(p.bytesToCopy)}`;
    let eta = "";
    if (p.phase === "copying" && app.speed > 0) {
      eta = `${fmtBytes(app.speed)}/s`;
      if (p.bytesToCopy > p.bytesCopied) eta += ` · about ${fmtDur((p.bytesToCopy - p.bytesCopied) / app.speed)} left`;
    }
    document.title = frac != null ? `${BRAND.title} · ${Math.round(frac * 100)}%` : `${BRAND.title} · Backing up…`;
    return `
      <div class="bar ${frac == null ? "busy" : ""}"><div style="width:${frac == null ? 30 : (frac * 100).toFixed(1)}%"></div></div>
      <div class="row small dim"><span>${esc(detail)}</span><span>${esc(eta)}</span></div>
      ${p.currentItem ? `<div class="tiny faint ellipsis">${esc(p.sourceName)} › ${esc(p.currentItem)}</div>` : ""}`;
  }

  function paintProgress() {
    const id = app.running?.dashId;
    for (const el of document.querySelectorAll("[data-progress]")) {
      el.innerHTML = el.dataset.progress === id ? progressHTML() : "";
    }
    for (const el of document.querySelectorAll("[data-headline]")) {
      const d = dash(el.dataset.headline);
      if (d) el.textContent = headline(d);
    }
  }

  // ---- Pages ----
  const warn = (title, text, buttons = "") => `
    <div class="warn"><div class="warn-icon">!</div><div class="grow"><div class="strong">${title}</div><div class="dim">${text}</div>
    ${buttons ? `<div class="buttons">${buttons}</div>` : ""}</div></div>`;

  function globalWarnings() {
    if (!("showDirectoryPicker" in window)) {
      return [warn("This browser can't reach your folders", "Open this file in Google Chrome or Microsoft Edge. Safari and Firefox don't support picking folders for reading and writing.")];
    }
    if (anyNeedsAccess() && dashes().every(d => d.sources.every(s => s.handle))) {
      return [warn("Chrome needs your OK again", "For your privacy, Chrome asks again for access to your folders each time this page is opened. One click covers every dashboard.",
        `<button class="primary" data-act="allow">Allow Access</button>`)];
    }
    return [];
  }

  function dashWarnings(d) {
    const out = [];
    const last = lastReport(d.id);
    if (last?.otherOwner && !isRunning(d.id)) {
      out.push(warn("Another install uses this backup folder",
        `“${esc(last.otherOwner)}” already backs up to ${destLabel(d)}. That's another computer with the same folder name${T().macApp ? ", or the Mac app version on this Mac" : ""}. Two installs in one folder would overwrite each other.`,
        `<button data-act="page" data-page="folders">Rename This ${T().computer}'s Folder</button> <button data-act="takeover" data-id="${esc(d.id)}">Take Over</button>`));
    }
    if (!d.oneDrive) {
      out.push(warn("Choose the OneDrive folder", T().odHint,
        `<button data-act="pick-onedrive">Choose OneDrive Folder…</button>`));
    }
    if (d.sources.some(x => x.enabled && !x.handle)) {
      out.push(warn("Add this dashboard's folders again", "“Remember folders between visits” is off, so pick or drag the folders in again for this visit. They keep their settings.",
        `<button data-act="page" data-page="folders">Open Folders</button>`));
    }
    if (!d.sources.length) {
      out.push(warn("Add the folders to back up", `Pick ${T().videosLabel}, Music or Pictures with one click, or drag several folders from ${T().files} at once. Desktop, Documents and Downloads need dragging.`,
        `<button data-act="page" data-page="folders">Open Folders</button>`));
    }
    return out;
  }

  function dashCard(d) {
    const last = lastReport(d.id);
    const icon = isRunning(d.id) ? "spin" : last ? oc(last.outcome) : "";
    const next = nextText(d);
    const on = d.sources.filter(s => s.enabled).length;
    return `
      <div class="card dash-card">
        <div class="row center gap">
          <div class="status-icon small-icon ${esc(icon)}">${isRunning(d.id) ? "↻" : last ? outcomeIcon(last.outcome) : "↑"}</div>
          <div class="grow">
            <button class="link-title" data-act="open" data-id="${esc(d.id)}">${esc(d.name)}</button>
            <div class="small dim" data-headline="${esc(d.id)}">${esc(headline(d))}</div>
          </div>
        </div>
        <div class="small">${destLabel(d)}</div>
        <div class="small dim">${on} of ${d.sources.length} folder${d.sources.length === 1 ? "" : "s"} on · ${esc(scheduleText(d.schedule))}${next && d.schedule.kind !== "manual" ? ` · next ${esc(lowerFirst(next))}` : ""}</div>
        ${statusLine(d)}
        <div data-progress="${esc(d.id)}"></div>
        <div class="buttons">
          ${isRunning(d.id) || isQueued(d.id)
            ? `<button data-act="stop" data-id="${esc(d.id)}">${isQueued(d.id) ? "Cancel" : "Stop"}</button>`
            : `<button class="primary" data-act="backup" data-id="${esc(d.id)}" ${d.oneDrive && on ? "" : "disabled"}>Back Up Now</button>`}
          <button data-act="open" data-id="${esc(d.id)}">Open</button>
        </div>
      </div>`;
  }

  function pageHome() {
    const ready = dashes().filter(d => d.oneDrive && d.sources.some(s => s.enabled));
    return `
      ${globalWarnings().join("")}
      <div class="row center home-bar">
        <span class="dim">${dashes().length} dashboard${dashes().length === 1 ? "" : "s"}. Backups run one at a time; the others wait their turn.${BRAND.maker ? ` ${esc(BRAND.name)} by <a href="${esc(BRAND.site)}" target="_blank" rel="noopener noreferrer">${esc(BRAND.siteLabel)}</a>.` : ""}</span>
        <span class="buttons"><button data-act="backup-all" ${ready.length ? "" : "disabled"}>Back Up All Now</button>
        <button data-act="new-dash">New Dashboard</button></span>
      </div>
      <div class="dash-grid">${dashes().map(dashCard).join("")}</div>`;
  }

  function pageOverview(d) {
    const last = lastReport(d.id);
    const on = d.sources.filter(x => x.enabled).map(x => esc(x.name));
    const icon = isRunning(d.id) ? "spin" : last ? oc(last.outcome) : "";
    return `
      ${globalWarnings().join("")}${dashWarnings(d).join("")}
      <div class="card">
        <div class="row center gap">
          <div class="status-icon ${esc(icon)}">${isRunning(d.id) ? "↻" : last ? outcomeIcon(last.outcome) : "↑"}</div>
          <div class="grow">
            <div class="title" data-headline="${esc(d.id)}">${esc(headline(d))}</div>
            <div class="dim">${esc(subline(d))}</div>
            ${statusLine(d)}
          </div>
          ${isRunning(d.id) || isQueued(d.id)
            ? `<button data-act="stop" data-id="${esc(d.id)}">${isQueued(d.id) ? "Cancel" : "Stop"}</button>`
            : `<button class="primary big" data-act="backup" data-id="${esc(d.id)}" ${d.oneDrive && d.sources.length ? "" : "disabled"}>Back Up Now</button>`}
        </div>
        <div data-progress="${esc(d.id)}"></div>
      </div>
      <div class="card">
        <div class="strong">Where the backup goes</div>
        <div>${destLabel(d)}</div>
        <div class="small dim">${on.length ? "Folders: " + on.join(", ") : "No folders switched on."}</div>
        <div class="small dim">Schedule: ${esc(scheduleText(d.schedule))}</div>
        <div class="buttons"><button data-act="page" data-page="folders">Change Folders</button>
          <button data-act="page" data-page="settings">Change Schedule</button>
          <button data-act="restore" ${d.oneDrive && !app.restoring ? "" : "disabled"}>Restore Files…</button></div>
        <div class="tiny faint ellipsis" id="restore-status"></div>
      </div>
      ${last && !isRunning(d.id) ? `
      <div class="card">
        <div class="row"><span class="strong">Last backup${last.selection ? " (selected folders)" : ""}</span><span class="small dim">${esc(fmtWhen(last.finished))} · took ${esc(fmtDur((new Date(last.finished) - new Date(last.started)) / 1000))}</span></div>
        <div class="stats">
          <div><b>${fmtNum(sum(last, "copied"))}</b><span>copied</span></div>
          <div><b>${esc(fmtBytes(sum(last, "bytesCopied")))}</b><span>written to OneDrive folder</span></div>
          <div><b>${fmtNum(sum(last, "unchanged"))}</b><span>already backed up</span></div>
          <div><b>${fmtNum(sum(last, "skipped") + sum(last, "failed"))}</b><span>skipped or failed</span></div>
        </div>
        ${last.issueCount || last.sources.some(x => x.note) ? `<div class="buttons"><button data-act="page" data-page="history">See Details</button></div>` : ""}
      </div>` : ""}`;
  }

  function pageFolders(d) {
    const lastNotes = new Map((lastReport(d.id)?.sources || []).map(x => [x.path, x.note]));
    for (const id of [...app.selected]) if (!d.sources.some(s => s.id === id)) app.selected.delete(id);
    const n = app.selected.size;
    const all = d.sources.length > 0 && n === d.sources.length;
    const rows = d.sources.map(src => {
      const perm = app.perms.get(src.id);
      const note = lastNotes.get(src.name);
      return `
        <div class="folder ${app.selected.has(src.id) ? "picked" : ""}">
          <input type="checkbox" class="pick" data-act="select" data-id="${esc(src.id)}" ${app.selected.has(src.id) ? "checked" : ""} aria-label="Select ${esc(src.name)}">
          <div class="folder-icon">▤</div>
          <div class="grow">
            <div class="strong">${esc(src.name)} ${src.backupName !== src.name ? `<span class="small dim">as “${esc(src.backupName)}”</span>` : ""}</div>
            ${!src.handle ? `<div class="small warn-text">Pick it or drag it into the box below again (folders are not remembered between visits).</div>`
              : perm !== "granted" ? `<div class="small warn-text">Needs access <button class="small-btn" data-act="allow-one" data-id="${esc(src.id)}">Allow</button></div>` : ""}
            ${note ? `<div class="small warn-text">${esc(note)}</div>` : ""}
          </div>
          <label class="switch" title="Back up ${esc(src.name)}"><input type="checkbox" data-act="toggle" data-id="${esc(src.id)}" ${src.enabled ? "checked" : ""} aria-label="Back up ${esc(src.name)}"><span></span></label>
        </div>`;
    }).join("");
    const others = dashes().filter(x => x.id !== d.id);
    const have = new Set(d.sources.map(x => x.name.toLowerCase()));
    const firstRun = dashes().length === 1 && !d.sources.length && !historyOf(d.id).length;
    return `
      ${globalWarnings().join("")}
      ${firstRun ? `<div class="card"><div class="row center"><span class="strong">Setting up on</span>${osChooser()}</div></div>` : ""}
      <div class="card">
        <div class="row center"><span class="strong">Folders in this dashboard</span>
          ${d.sources.length ? `<label class="check small"><input type="checkbox" data-act="select-all" ${all ? "checked" : ""}> Select all</label>` : ""}</div>
        ${n ? `<div class="bulk"><span class="strong">${n} selected</span>
          <button data-act="bulk" data-op="backup" ${d.oneDrive && !isRunning(d.id) ? "" : "disabled"}>Back Up Selected Now</button>
          <button data-act="bulk" data-op="on">Turn On</button><button data-act="bulk" data-op="off">Turn Off</button>
          ${others.length ? `<select data-act="bulk-move" aria-label="Move selected folders to another dashboard"><option value="">Move to…</option>${others.map(o => `<option value="${esc(o.id)}">${esc(o.name)}</option>`).join("")}</select>` : ""}
          <button data-act="bulk" data-op="remove">Remove</button>
          <button class="link" data-act="select-none">Clear</button></div>` : ""}
        ${rows || `<div class="dim">No folders yet.</div>`}
        ${app.data.general.os === "windows" ? `<div class="small dim">If OneDrive's own “Back up important PC folders” is on (OneDrive settings › Sync and back up), Desktop, Documents and Pictures already live in OneDrive: don't add them here too.</div>` : ""}
        <div class="strong add-title">Add folders</div>
        <div class="buttons">
          <button data-act="pick-source" data-start="videos" ${have.has(T().videosLabel.toLowerCase()) ? "disabled" : ""}>${T().videosLabel}</button>
          <button data-act="pick-source" data-start="music" ${have.has("music") ? "disabled" : ""}>Music</button>
          <button data-act="pick-source" data-start="pictures" ${have.has("pictures") ? "disabled" : ""}>Pictures</button>
          <button data-act="pick-source" data-start="documents">Other Folder…</button>
        </div>
        <div class="small dim">Each button opens Chrome's folder picker at that folder: click Select. Chrome's picker takes one folder at a time.</div>
        <div id="drop" class="drop">
          <div class="strong">Drag several folders here at once</div>
          <div class="small dim">In ${T().files}, ${T().multi} the folders you want (for example Desktop, Documents and Downloads in ${T().home}), then drag them all onto this box. Desktop, Documents and Downloads can only be added this way.</div>
        </div>
      </div>
      <div class="card">
        <div class="strong">OneDrive</div>
        <div class="field"><label>OneDrive folder</label>
          <div class="row center gap"><span class="grow">${d.oneDrive ? esc(d.oneDrive.name) : `<span class="dim">Not chosen</span>`}</span>
          ${d.oneDrive && app.perms.get(`od:${d.id}`) !== "granted" ? `<button class="small-btn" data-act="allow-od">Allow</button>` : ""}
          <button data-act="pick-onedrive">${d.oneDrive ? "Change…" : "Choose…"}</button></div></div>
        <div class="field"><label for="f-folder">Backup folder in OneDrive</label><input id="f-folder" data-field="backupFolderName" value="${esc(d.backupFolderName)}"></div>
        <div class="field"><label for="f-mac">This ${T().computer}'s folder</label><input id="f-mac" data-field="computerName" value="${esc(d.computerName)}" placeholder="${esc(T().placeholder)}"></div>
        ${app.data.general.os === "windows" ? `<div class="small dim">Synced SharePoint libraries appear in File Explorer under your organisation's name (not under OneDrive). Colleagues can open them, so never pick one here.</div>` : ""}
        <div class="small dim">Files go to ${destLabel(d)} › &lt;folder&gt;. Give each ${T().computer} its own name. Renaming starts a fresh copy; the old one stays in OneDrive until you delete it there.</div>
        <div class="small dim">While a file copies, Chrome writes it as &lt;name&gt;.crswap beside the final file, and OneDrive may start uploading that temporary file. ${T().macApp ? "For very large folders such as Movies, the Mac app version avoids that extra upload traffic." : "Expect extra upload traffic for very large folders such as Videos."}</div>
      </div>`;
  }

  function pageHistory(d) {
    const list = historyOf(d.id);
    if (!list.length) return `<div class="card dim">No backups yet. Each backup of this dashboard shows up here with what was copied and anything that went wrong.</div>`;
    const sel = list.find(r => r.id === app.selectedRun[d.id]) || list[0];
    const items = list.map(r => {
      const copied = sum(r, "copied");
      const line = r.outcome === "failed" ? (r.message || "Failed") : r.outcome === "cancelled" ? `Stopped · ${fmtNum(copied)} copied`
        : copied ? `${fmtNum(copied)} files · ${fmtBytes(sum(r, "bytesCopied"))}` : "No changes";
      return `<button class="run ${r.id === sel.id ? "selected" : ""}" data-act="select-run" data-id="${esc(r.id)}">
        <span class="badge ${esc(oc(r.outcome))}">${outcomeIcon(r.outcome)}</span>
        <span class="grow"><span>${esc(fmtWhen(r.started))}</span><span class="tiny dim ellipsis">${esc(line)}</span></span></button>`;
    }).join("");
    const del = sum(sel, "deleted") > 0;
    const srcRows = sel.sources.map(x => `<tr><td>${esc(x.name)}${x.note ? `<div class="tiny ${x.unreadable || x.incomplete ? "warn-text" : "dim"}">${esc(x.note)}</div>` : ""}</td>
      <td>${fmtNum(x.copied)}</td><td>${fmtNum(x.unchanged)}</td><td>${fmtNum(x.skipped)}</td><td>${fmtNum(x.failed)}</td>${del ? `<td>${fmtNum(x.deleted)}</td>` : ""}</tr>`).join("");
    return `
      <div class="history">
        <div class="runs">${items}<button class="link" data-act="clear-history">Clear this dashboard's history</button></div>
        <div class="grow">
          <div class="card">
            <div class="row center"><span class="title ${esc(oc(sel.outcome))}-text">${outcomeIcon(sel.outcome)} ${esc(outcomeTitle(sel.outcome))}</span>
              <button data-act="log" data-id="${esc(sel.id)}">Download Log</button></div>
            <div class="dim">${esc(new Date(sel.started).toLocaleString())} · took ${esc(fmtDur((new Date(sel.finished) - new Date(sel.started)) / 1000))}${sel.trigger ? ` · ${esc(sel.trigger)}` : ""}${sel.selection ? " · selected folders only" : ""}</div>
            ${sel.message ? `<div>${esc(sel.message)}</div>` : ""}
            ${sel.namesHidden ? `<div class="small dim">File names were not kept for this backup (General › Privacy).</div>` : ""}
            ${sel.sources.length ? `<table><tr><th>Folder</th><th>Copied</th><th>Unchanged</th><th>Skipped</th><th>Failed</th>${del ? "<th>Removed</th>" : ""}</tr>${srcRows}</table>` : ""}
          </div>
          ${sel.removed?.length ? `<details class="card"><summary class="strong">Removed from the backup (${sel.removed.length < sum(sel, "deleted") ? `first ${sel.removed.length} of ${fmtNum(sum(sel, "deleted"))}` : sel.removed.length})</summary>
            ${sel.removed.map(p => `<div class="small mono">🗑 ${esc(p)}</div>`).join("")}</details>` : ""}
          ${sel.issues.length ? `<div class="card"><div class="strong">Problems (${sel.issueCount > sel.issues.length ? `first ${sel.issues.length} of ${fmtNum(sel.issueCount)}` : sel.issueCount})</div>
            ${sel.issues.map(i => `<div class="issue"><span class="${i.kind === "failed" ? "fail-text" : "dim"}">${i.kind === "failed" ? "✕" : "−"}</span>
              <div><div class="small mono">${esc(i.path)}</div><div class="tiny dim">${esc(i.reason)}</div></div></div>`).join("")}</div>` : ""}
        </div>
      </div>`;
  }

  function pageSettings(d) {
    const sch = d.schedule;
    const ex = d.excludes.map(x => (x === "Icon\r" ? "Icon\\r" : x)).join("\n");
    const times = Engine.scheduleTimes(sch);
    return `
      <div class="card">
        <div class="field"><label for="f-name">Dashboard name</label><input id="f-name" data-field="name" value="${esc(d.name)}" maxlength="60"></div>
      </div>
      <div class="card">
        <div class="strong">Schedule</div>
        <div class="field"><label for="f-sched">Back up</label>
          <select id="f-sched" data-field="schedule.kind">
            ${[["manual", "Only when I click Back Up Now"], ["daily", "At set times"], ["hourly", "Every hour"], ["every6Hours", "Every 6 hours"]]
              .map(([v, t]) => `<option value="${v}" ${sch.kind === v ? "selected" : ""}>${t}</option>`).join("")}
          </select></div>
        ${sch.kind === "daily" ? `
          <div class="field"><label>At</label>
            <div class="times">
              ${times.map((t, i) => `<span class="time-chip"><input type="time" data-field="schedule.time" data-index="${i}" value="${pad(t.hour)}:${pad(t.minute)}" aria-label="Backup time ${i + 1}">
                ${times.length > 1 ? `<button class="icon-btn" data-act="time-remove" data-index="${i}" aria-label="Remove this time" title="Remove this time">×</button>` : ""}</span>`).join("")}
              ${times.length < 6 ? `<button class="small-btn" data-act="time-add">Add a time</button>` : ""}
            </div></div>
          <div class="field"><label>On</label>
            <div class="days">
              ${[1, 2, 3, 4, 5, 6, 0].map(x => `<label class="day ${sch.days.includes(x) ? "on" : ""}"><input type="checkbox" data-field="schedule.day" value="${x}" ${sch.days.includes(x) ? "checked" : ""}>${DAY_NAMES[x]}</label>`).join("")}
              <button class="link" data-act="days" data-set="all">Every day</button><button class="link" data-act="days" data-set="weekdays">Weekdays</button>
            </div></div>` : ""}
        ${statusLine(d)}
        <div class="small dim">${esc(scheduleText(sch))}${nextText(d) && sch.kind !== "manual" ? `. Next: ${esc(lowerFirst(nextText(d)))}` : ""}. Scheduled backups run while this tab is open. A backup missed while the ${T().computer} slept or the tab was closed runs soon after you come back.</div>
      </div>
      <div class="card">
        <div class="strong">Deleted files</div>
        <label class="check"><input type="radio" name="del" data-field="deletionPolicy" value="keep" ${d.deletionPolicy === "keep" ? "checked" : ""}> Keep them in the backup</label>
        <label class="check"><input type="radio" name="del" data-field="deletionPolicy" value="mirror" ${d.deletionPolicy === "mirror" ? "checked" : ""}> Remove them from the backup too</label>
        <div class="small dim">${d.deletionPolicy === "keep"
          ? "Safest. The backup only grows, so a file deleted by mistake can still be restored."
          : `The backup matches your ${T().computer}. Removed files go to the OneDrive recycle bin, where your organisation's retention rules apply. OneDrive Backup skips removal when a folder could not be read fully or more than half of it would go, and lists every removed file in History.`}</div>
      </div>
      <div class="card">
        <div class="strong">Leave out</div>
        <label class="check"><input type="checkbox" data-field="skipHidden" ${d.skipHidden ? "checked" : ""}> Skip hidden files (names starting with a dot)</label>
        <textarea id="f-ex" data-field="excludes" rows="7" spellcheck="false">${esc(ex)}</textarea>
        <div class="row"><span class="small dim">One pattern per line. * matches anything: *.tmp, node_modules, .DS_Store. App bundles (.app) are always skipped.</span>
          <button class="small-btn" data-act="reset-ex">Reset</button></div>
      </div>
      <div class="card">
        <div class="strong">Dashboard</div>
        <div class="buttons"><button data-act="duplicate">Duplicate Settings Into a New Dashboard</button>
          <button data-act="delete-dash" ${dashes().length > 1 ? "" : "disabled"}>Delete This Dashboard…</button></div>
        <div class="small dim">Deleting removes the dashboard and its history from this page. Its backup in OneDrive stays.</div>
      </div>`;
  }

  const osChooser = () => `
    <div class="os-choice" role="radiogroup" aria-label="This computer">
      ${Object.entries(TERMS).map(([k, t]) => `<label class="os ${app.data.general.os === k ? "on" : ""}"><input type="radio" name="os" data-field="os" value="${k}" ${app.data.general.os === k ? "checked" : ""}>${t.label}</label>`).join("")}
    </div>`;

  /// The maker's About card (branded builds only).
  const aboutCard = () => !BRAND.maker ? "" : `
      <div class="card about">
        <div class="row center gap">
          <div class="about-logo">${BRAND.logo("ab")}</div>
          <div class="grow">
            <div class="title">${esc(BRAND.name)}</div>
            <div class="dim">Created by <a href="${esc(BRAND.site)}" target="_blank" rel="noopener noreferrer">${esc(BRAND.siteLabel)}</a></div>
            <div class="small dim">Questions, feedback and security reports: <a href="mailto:${esc(BRAND.contact)}">${esc(BRAND.contact)}</a></div>
          </div>
        </div>
        <div class="small dim">${esc(BRAND.name)} is part of the ${esc(BRAND.maker)} family of tools for Mac and Windows. It runs entirely in your browser and sends nothing to ${esc(BRAND.maker)}: your files go only to your own OneDrive folder.</div>
      </div>`;

  function pageGeneral() {
    const g = app.data.general;
    return `${aboutCard()}
      <div class="card">
        <div class="strong">This computer</div>
        ${osChooser()}
        <div class="small dim">Changes the instructions (${esc(TERMS.mac.files)} or ${esc(TERMS.windows.files)}), the default folder names, and the files left out. Detected: ${esc(TERMS[Engine.detectOS(navigator)].label)}.</div>
      </div>
      <div class="card">
        <div class="strong">While backing up</div>
        <label class="check"><input type="checkbox" data-field="keepAwake" ${g.keepAwake ? "checked" : ""}> Keep the screen awake</label>
        <div class="small dim">Chrome may put tabs you are not looking at to sleep. Add this page under Chrome Settings › Performance › "Always keep these sites active", or keep it in its own window.${T().macApp ? " For backups with no browser open, use the Mac app version." : ""}</div>
        ${"Notification" in window && Notification.permission === "default" ? `<div class="buttons"><button data-act="notify">Show a notification after scheduled backups</button></div>` : ""}
      </div>
      <div class="card">
        <div class="strong">Privacy</div>
        <div class="small dim">Chrome keeps one shared storage area for every HTML file opened from disk. Another local HTML file you open in this Chrome profile, such as a downloaded attachment, could read what this page stores there and ask for access to the same folders. The safest setup is a Chrome profile used only for this backup page: Chrome menu › Profiles › Add, then open ${esc(BRAND.fileName)} in that profile.</div>
        <label class="check"><input type="checkbox" data-field="rememberFolders" ${g.rememberFolders ? "checked" : ""}> Remember folders between visits</label>
        <div class="small dim">Off: folder access stays in this tab only, and you pick or drag the folders in each time you open Engine. Scheduled backups still run while the tab stays open.</div>
        <label class="check"><input type="checkbox" data-field="keepFileNames" ${g.keepFileNames ? "checked" : ""}> Keep file names in history</label>
        <div class="small dim">Off: History keeps counts, folder names and reasons, without the names of your files. Past entries are not changed.</div>
      </div>
      <div class="card">
        <div class="strong">This page's data</div>
        <div class="small dim">Dashboards, folder access and history are stored in this Chrome profile, not in OneDrive. Clearing Chrome's site data removes them; the backups stay.</div>
        <div class="buttons"><button data-act="forget">Forget Everything…</button></div>
      </div>`;
  }

  // ---- Rendering ----
  let renderPending = false;
  /// For redraws nobody asked for (a scheduled backup starting or ending):
  /// wait while a text field or menu on the page has focus, so typing is not lost.
  function renderBackground() {
    const f = document.activeElement;
    if (f && $("#page").contains(f) && /^(INPUT|TEXTAREA|SELECT)$/.test(f.tagName) && f.type !== "checkbox") {
      renderPending = true;
      $("#notice").innerHTML = app.notice ? `<div class="notice"><span class="grow">${esc(app.notice)}</span></div>` : "";
      return;
    }
    render();
  }
  document.addEventListener("focusout", () => setTimeout(() => {
    if (renderPending && !$("#page").contains(document.activeElement)) { renderPending = false; render(); }
  }, 0));

  function sidebar() {
    const items = dashes().map(d => {
      const last = lastReport(d.id);
      const state = isRunning(d.id) ? "running" : isQueued(d.id) ? "waiting" : last ? oc(last.outcome) : "new";
      const active = app.view === "dash" && d.id === app.data.activeId;
      return `<button class="dash-link ${active ? "active" : ""}" data-act="open" data-id="${esc(d.id)}">
        <span class="dot ${esc(state)}" aria-hidden="true"></span><span class="ellipsis">${esc(d.name)}</span></button>`;
    }).join("");
    $("#nav").innerHTML = `
      <button class="${app.view === "home" ? "active" : ""}" data-act="home">All Dashboards</button>
      <div class="nav-label">Dashboards</div>
      ${items}
      <button class="nav-add" data-act="new-dash">+ New Dashboard</button>
      <div class="nav-label"></div>
      <button class="${app.view === "general" ? "active" : ""}" data-act="general">General</button>`;
  }

  const PAGES = { overview: ["Overview", pageOverview], folders: ["Folders", pageFolders], history: ["History", pageHistory], settings: ["Settings", pageSettings] };

  function render() {
    renderPending = false;
    sidebar();
    let title, body, tabs = "";
    if (app.view === "home") { title = "All Dashboards"; body = pageHome(); }
    else if (app.view === "general") { title = "General"; body = pageGeneral(); }
    else {
      const d = dash();
      title = d.name;
      tabs = `<div class="tabs" role="tablist">${Object.entries(PAGES).map(([k, [t]]) =>
        `<button role="tab" aria-selected="${app.page === k}" tabindex="${app.page === k ? 0 : -1}" class="${app.page === k ? "active" : ""}" data-act="page" data-page="${k}">${t}</button>`).join("")}</div>`;
      body = PAGES[app.page][1](d);
    }
    $("#page-title").textContent = title;
    $("#brand-sub").textContent = BRAND.maker ? `by ${BRAND.maker} · for ${T().label}` : `for ${T().label}`;
    $("#foot-text").textContent = `Runs in Chrome or Edge. Nothing leaves ${T().thisComputer} except through OneDrive.`;
    $("#tabs").innerHTML = tabs;
    $("#notice").innerHTML = app.notice
      ? `<div class="notice"><span class="grow">${esc(app.notice)}</span><button class="icon-btn" data-act="dismiss" title="Dismiss" aria-label="Dismiss message">×</button></div>` : "";
    $("#page").innerHTML = body;
    paintProgress();
    wireDrop();
    if (!app.running) document.title = BRAND.title;
  }

  // ---- Events ----
  document.addEventListener("click", async e => {
    const t = e.target.closest("[data-act]");
    if (!t || t.tagName === "SELECT" || (t.tagName === "INPUT" && t.type !== "button")) return;
    const d = dash();
    const id = t.dataset.id;
    const src = id && d.sources.find(x => x.id === id);
    switch (t.dataset.act) {
      case "home": app.view = "home"; app.notice = null; render(); break;
      case "general": app.view = "general"; render(); break;
      case "open": openDash(id); break;
      case "page": app.page = t.dataset.page; app.selected.clear(); render(); break;
      case "new-dash": newDashboard(); break;
      case "duplicate": {
        const copy = { ...d, id: crypto.randomUUID(), name: `${d.name} copy`.slice(0, 60), sources: [] };
        const nd = Engine.cleanDashboard(copy, dashes().length, new Set(), new Set(dashes().flatMap(x => [x.id, ...x.sources.map(s => s.id)])));
        nd.oneDrive = d.oneDrive;
        setSchedule(nd, {});
        dashes().push(nd);
        app.history[nd.id] = [];
        if (d.oneDrive) app.perms.set(`od:${nd.id}`, app.perms.get(`od:${d.id}`));
        app.data.activeId = nd.id;
        app.page = "folders";
        await save();
        setNotice(`Made "${nd.name}" with the same OneDrive folder, schedule and rules. Add its folders here.`);
        break;
      }
      case "delete-dash": deleteDashboard(d.id); break;
      case "backup": startBackup(id || d.id, "manual"); break;
      case "backup-all": {
        const ready = dashes().filter(x => x.oneDrive && x.sources.some(s => s.enabled));
        await requestAccess(ready);
        for (const x of ready) startBackup(x.id, "queued");
        break;
      }
      case "stop": stopBackup(id || d.id); break;
      case "allow": await requestAccess(); tick(); break;
      case "allow-od":
        try { app.perms.set(`od:${d.id}`, await d.oneDrive.requestPermission({ mode: "readwrite" })); } catch {}
        render();
        break;
      case "allow-one":
        if (src) {
          try { app.perms.set(src.id, await src.handle.requestPermission({ mode: "read" })); }
          catch { setNotice(`Chrome won't re-open ${src.name} by itself. Remove it and drag it in from ${T().files} again.`); }
          render();
        }
        break;
      case "pick-source": pickSource(t.dataset.start || "documents"); break;
      case "pick-onedrive": pickOneDrive(); break;
      case "select-none": app.selected.clear(); render(); break;
      case "bulk": bulk(t.dataset.op); break;
      case "restore": restore(); break;
      case "takeover": takeOver(id); break;
      case "select-run": app.selectedRun[d.id] = id; render(); break;
      case "log": { const r = historyOf(d.id).find(x => x.id === id); if (r) downloadLog(d, r); break; }
      case "clear-history":
        if (confirm(`Clear the history of "${d.name}"? Its backup in OneDrive is not touched.`)) { app.history[d.id] = []; await saveHistory(); render(); }
        break;
      case "reset-ex": d.excludes = Engine.DEFAULT_EXCLUDES.slice(); await save(); render(); break;
      case "time-add": {
        const times = Engine.scheduleTimes(d.schedule);
        const free = Engine.nextFreeTime(times);
        if (!free) break;
        setSchedule(d, { times: [...times, free] });
        await save(); render();
        break;
      }
      case "time-remove": {
        setSchedule(d, { times: Engine.scheduleTimes(d.schedule).filter((_, i) => i !== Number(t.dataset.index)) });
        await save(); render();
        break;
      }
      case "days":
        setSchedule(d, { days: t.dataset.set === "weekdays" ? [1, 2, 3, 4, 5] : [0, 1, 2, 3, 4, 5, 6] });
        await save(); render();
        break;
      case "notify": try { await Notification.requestPermission(); } catch {} render(); break;
      case "forget":
        if (confirm("Forget all dashboards, folder access and history in this browser? Your files and the backups in OneDrive are not touched.")) {
          DB.db.close();
          indexedDB.deleteDatabase(DB_NAME);
          indexedDB.deleteDatabase(OLD_DB_NAME);
          location.reload();
        }
        break;
      case "dismiss": app.notice = null; render(); break;
    }
  });

  document.addEventListener("change", async e => {
    const t = e.target;
    const d = dash();
    const g = app.data.general;
    if (t.dataset.act === "toggle") {
      const src = d.sources.find(x => x.id === t.dataset.id);
      if (src) { src.enabled = t.checked; await save(); render(); }
      return;
    }
    if (t.dataset.act === "select") { t.checked ? app.selected.add(t.dataset.id) : app.selected.delete(t.dataset.id); render(); return; }
    if (t.dataset.act === "select-all") { app.selected = new Set(t.checked ? d.sources.map(s => s.id) : []); render(); return; }
    if (t.dataset.act === "bulk-move") { if (t.value) bulk("move", t.value); return; }
    switch (t.dataset.field) {
      case "name": d.name = t.value.trim().slice(0, 60) || d.name; break;
      case "backupFolderName": d.backupFolderName = Engine.safeName(t.value, T().defFolder); break;
      case "computerName": d.computerName = Engine.safeName(t.value, T().defComputer); break;
      case "os": setOS(t.value); return;
      case "schedule.kind": setSchedule(d, { kind: t.value }); break;
      case "schedule.time": {
        const [h, m] = t.value.split(":").map(Number);
        const times = Engine.scheduleTimes(d.schedule).map((x, i) => (i === Number(t.dataset.index) ? { hour: h || 0, minute: m || 0 } : x));
        const before = times.length;
        setSchedule(d, { times });
        if (d.schedule.times.length < before) app.notice = `${pad(h)}:${pad(m)} was already in the list, so the two were merged.`;
        break;
      }
      case "schedule.day": {
        const x = Number(t.value);
        const days = new Set(d.schedule.days);
        t.checked ? days.add(x) : days.delete(x);
        if (!days.size) { setNotice("Pick at least one day."); render(); return; }
        setSchedule(d, { days: [...days] });
        break;
      }
      case "deletionPolicy": d.deletionPolicy = t.value === "mirror" ? "mirror" : "keep"; break;
      case "skipHidden": d.skipHidden = t.checked; break;
      case "excludes": d.excludes = t.value.split("\n").map(x => (x.trim() === "Icon\\r" ? "Icon\r" : x)).filter(x => x.trim()); break;
      case "keepAwake": g.keepAwake = t.checked; break;
      case "rememberFolders": g.rememberFolders = t.checked; break;
      case "keepFileNames": g.keepFileNames = t.checked; break;
      default: return;
    }
    await save();
    render();
  });

  function wireDrop() {
    const zone = $("#drop");
    if (!zone) return;
    zone.addEventListener("dragover", e => { e.preventDefault(); zone.classList.add("over"); });
    zone.addEventListener("dragleave", () => zone.classList.remove("over"));
    zone.addEventListener("drop", async e => {
      e.preventDefault();
      zone.classList.remove("over");
      // Ask for every handle before the first await: the drop data goes away after this event.
      const pending = [...e.dataTransfer.items].filter(i => i.kind === "file" && i.getAsFileSystemHandle).map(i => i.getAsFileSystemHandle());
      if (!pending.length) { setNotice("This browser can't take folders by drag and drop. Use Chrome or Edge."); return; }
      const folders = [];
      let files = 0, refused = 0;
      for (const p of pending) {
        try {
          const h = await p;
          if (h?.kind === "directory") folders.push(h); else files++;
        } catch { refused++; }
      }
      await addHandles(folders);
      const extra = [];
      if (files) extra.push(`${files} single file${files === 1 ? "" : "s"} ignored (drop folders)`);
      if (refused) extra.push(`Chrome refused ${refused} folder${refused === 1 ? "" : "s"}; add the folders inside with Other Folder… instead`);
      if (extra.length) setNotice([app.notice, extra.join(". ") + "."].filter(Boolean).join(" "));
    });
  }

  // Tabs follow the usual keyboard pattern: ← → (and Home/End) move between them.
  document.addEventListener("keydown", e => {
    if (!e.target.matches?.('#tabs [role="tab"]')) return;
    const keys = Object.keys(PAGES);
    const i = keys.indexOf(app.page);
    const to = { ArrowRight: (i + 1) % keys.length, ArrowLeft: (i - 1 + keys.length) % keys.length, Home: 0, End: keys.length - 1 }[e.key];
    if (to === undefined) return;
    e.preventDefault();
    app.page = keys[to];
    app.selected.clear();
    render();
    $(`#tabs [data-page="${keys[to]}"]`)?.focus();
  });

  window.addEventListener("beforeunload", e => { if (app.running) { e.preventDefault(); e.returnValue = ""; } });
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") { if (app.running) holdAwake(true); tick(); }
  });

  // ---- Start ----
  (async () => {
    try {
      await DB.open();
      if (!(await DB.get("app")) && !(await DB.get("settings"))) await moveOldStorage();
      let raw = await DB.get("app");
      let rawHistory = await DB.get("history2");
      // Earlier single-dashboard versions kept "settings" and "history": move them into dashboard 1.
      const legacy = !raw ? await DB.get("settings") : null;
      if (legacy) { raw = legacy; rawHistory = await DB.get("history"); }
      // Checked, not trusted: other local pages can write to this storage.
      app.data = Engine.cleanApp(raw, crypto.randomUUID(), Engine.detectOS(navigator));
      app.history = Engine.cleanHistoryMap(rawHistory, dashes().map(d => d.id), dashes()[0].id);
      // Schedules saved before start points existed count from now.
      let fixed = false;
      for (const d of dashes()) if (!d.schedule.since) { setSchedule(d, {}); fixed = true; }
      if (fixed && raw) await save();
      if (!raw && app.data.general.os === "windows") {
        for (const d of dashes()) { d.backupFolderName = TERMS.windows.defFolder; d.computerName = TERMS.windows.defComputer; }
      }
      if (!raw || legacy) {
        await save();
        await saveHistory();
        if (legacy) { await DB.del("settings"); await DB.del("history"); }
      }
      await refreshPerms();
    } catch (e) {
      app.data = app.data || Engine.cleanApp(null, crypto.randomUUID(), Engine.detectOS(navigator));
      app.notice = `OneDrive Backup couldn't open its storage in this browser (${e.message}). Settings won't be kept.`;
    }
    const first = dashes()[0];
    if (dashes().length === 1 && !first.sources.length && !historyOf(first.id).length) { app.view = "dash"; app.page = "folders"; }
    if (!app.notice) await sleepCheck();
    beat();
    render();
    setInterval(tick, 60e3);
    setTimeout(tick, 5e3);
  })();
})();
