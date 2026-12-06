# OneDrive Backup

`onedrive-backup.html` is a single offline file that backs up folders from Chrome or Edge,
on a Mac or a Windows PC:
it copies new and changed files from Mac folders into the OneDrive folder, and
the OneDrive app uploads them. No install, no network access of its own.

Open it by double-clicking (or drag it into Chrome). Safari and Firefox can't
use it: they lack the folder read/write API.

## Two builds

`build.mjs` makes two pages from the same source:

- `onedrive-backup.html`: no maker branding (the build fails if "arcmac" appears in it).
- `arcmac-onedrive-backup.html`: the arcmac logo (sidebar, tab icon, About), "Created by
  arcmac.app" with support@arcmac.app in the footer, General › About and All Dashboards,
  "arcmac" in the window title, notifications, log header and log file names. The logo is
  drawn in `brand/logo.mjs`.

Both behave identically; `run-tests.sh` runs every check against each.

## Mac or Windows

General › This computer (also offered on first run, detected automatically).
Windows changes the instructions (File Explorer, Ctrl-click, `%UserProfile%`),
the quick button (Videos instead of Movies), the default names (PC Backup /
My PC), and leaves out Thumbs.db, desktop.ini and the recycle bin. On Windows
the OneDrive folder is usually `C:\Users\<you>\OneDrive - <organisation>`. If
OneDrive's own "Back up important PC folders" is on, Desktop, Documents and
Pictures already sync: don't add them here too.

## Dashboards, folders, schedule

- **Dashboards:** each dashboard is its own backup job with its own folders,
  OneDrive folder, schedule, rules and history. **All Dashboards** shows them
  side by side; **Back Up All Now** runs them one after another. A folder can
  belong to only one dashboard, and no two folders share a OneDrive folder.
- **Several folders at once:** ⌘-click folders in Finder and drag them onto the
  Folders page together. Movies, Music and Pictures have one-click buttons.
  Tick folders in the list to turn them on or off, remove them, move them to
  another dashboard, or back up just those now.
- **Schedule:** at set times (up to six a day) on chosen days, every hour, every
  6 hours, or only by hand. Missed times run when the tab is open again.

## Differences from the Mac app version

- Backups run only while the tab is open. The app runs from the menu bar.
- Chrome asks again for folder access each time the page opens (one click).
- Chrome won't pick Desktop, Documents or Downloads themselves in its folder
  picker. Drag them from Finder onto the Folders page instead.
- A browser can't set modification dates, so "unchanged" means: same size, and
  the backup copy was written after the original last changed.
- Every byte is read and written through the browser, so copies take real disk
  space (no APFS clones) and big folders are slower than in the app.
- While a file copies, Chrome writes it as `<name>.crswap` beside the final file
  (inside the OneDrive folder) and renames it into place at the end. The
  finished file appears in one step, but OneDrive may start uploading the
  temporary file, so large files can cost extra upload traffic.
- Chrome may put a background tab to sleep (Memory Saver / Energy Saver). The
  page notices afterwards and says backups were missed; add it under Chrome
  Settings › Performance › "Always keep these sites active" to avoid that.
- It writes a `.onedrive-backup-owner` marker into each computer folder and
  also reads the Mac app version's older marker, so two installs never share
  one computer folder by accident (Take Over switches it).

## Security notes

- Chrome keeps one shared storage area for every HTML file opened from disk.
  The page therefore checks everything it reads back (settings, history) and
  resets or drops anything of the wrong shape, and escapes every value it
  shows.
- A Content-Security-Policy allows only the page's own two scripts (by SHA-256, set
  by `build.mjs`) and blocks all network requests, so even injected markup
  could neither run nor send anything anywhere.
- Settings › Privacy: turn off **Remember folders between visits** to keep
  folder access in the tab only, and **Keep file names in history** to keep
  counts without file names. Best of all, open onedrive-backup.html in a Chrome
  profile used only for this page.
- Keep onedrive-backup.html in a folder only you can change: whoever can edit the file
  gets the folder access you grant it. Check it against the SHA-256 printed by
  `run-tests.sh` before sharing.

## Develop

    npm i jsdom fake-indexeddb
    ./run-tests.sh        # build, then engine, page, privacy and attack tests
