# Kosha

Backs up your Mac's Desktop, Documents, Pictures, Movies, Music and Downloads to your
OneDrive for work or school, on a schedule, from the menu bar.
## Screenshots

![Menu bar popover](screenshots/image-1796538093338.png)
![Setup](screenshots/image-1796538093338.png)

Kosha copies new and changed files into the OneDrive folder on your Mac
(`~/Library/CloudStorage/OneDrive-<organisation>`), under
`Mac Backup/<this Mac>/<folder>`. The OneDrive app then uploads them. Kosha
never asks for your Microsoft password and needs no Azure app registration.

## Build

```sh
cd ~/Pictures/Kosha
./build.sh --open
tools/check.sh
tools/selftest.sh             # /tmp only
tools/selftest.sh --onedrive  # also checks file replacement inside your OneDrive
tools/make_dmg.sh && open dist
```

Needs macOS 15 or later on Apple silicon, Swift 6.2 or later (Command Line
Tools are enough).

## What Kosha can do

**Backing up**
- Copies Desktop, Documents, Pictures, Movies, Music and Downloads, or any folders you add, into your OneDrive folder on this Mac. The OneDrive app then uploads them.
- Copies only new and changed files after the first backup.
- Copies each file safely: it writes a temporary copy first and swaps it in only when it is complete, so a backup copy is never half-written.
- Keeps each Mac's backup in its own folder in OneDrive, so two Macs can back up to the same account.
- You name the backup folder in OneDrive during setup, and can add the date and time
  to it, for example "Mac Backup 2026-12-05 18.30". The date marks when the backup
  began; later backups keep updating that folder.
- Setup lists Desktop, Documents, Pictures, Movies, Music and Downloads with their
  sizes, and Add Another Folder… adds any other folder.
- Works with more than one OneDrive account and lets you pick which one to use.

**Scheduling**
- Runs every hour, every 6 hours, every day or every week at the time you choose, or only when you press Back Up Now.
- Counts the schedule from when you set it, so the first backup doesn't have to be started by hand.
- Can skip scheduled backups while the Mac is on battery.
- Pauses for an hour, until tomorrow, or until you resume.
- Opens at login if you want it to.

**Deleted files**
- By default a file you delete on the Mac stays in the backup, so a mistake can be undone.
- You can choose to have deleted files removed from the backup too. Kosha won't remove anything when a folder couldn't be read fully or more than half of a folder would go.

**Skipping files**
- Leaves out caches, temporary files and similar clutter using a list you can edit.
- Can skip hidden files (names starting with a dot).

**Saving space**
- Can free up space once OneDrive has uploaded a file. The file stays in OneDrive and downloads again when you open it.

**Restoring**
- Restore Files… brings files back from the backup to the Kosha Restore folder or a
  folder you choose, without overwriting anything.
- Show Backup in Finder opens the backup folder.

**Seeing what happened**
- The menu-bar icon shows a check when all is well, a filling ring while copying, "!" when something needs attention, and pause bars while paused.
- The popover shows each folder's status, the last backup, the next one, and Back Up Now.
- The dashboard has a card for each folder with its last backup, files copied and status.
- History lists every backup, with a log you can open.
- A notification when a backup finishes or has a problem. Scheduled runs that copied nothing stay quiet.

**Safety**
- Never asks for your Microsoft password. It only copies files on your Mac.
- Stops if the OneDrive folder disappears, instead of filling your disk.
- Refuses SharePoint and shared libraries that aren't yours, and backup folders that are links to somewhere else.
- Marks its backup folder as its own, so it won't overwrite another Mac's backup by mistake.
- If you quit during a backup, it asks first. Files already copied stay, and the next backup picks up the rest.

**Look**
- Light and dark mode, warm off-white surfaces, green for healthy status.

Support: support@arcmac.app

## Details and limits

What Kosha does in the cases people ask about. "Not yet" marks a gap that is
a product decision still to make, not something Kosha quietly handles.

**First backup**
- The first backup copies every file in the chosen folders, apart from the skipped
  types below. After that, only new and changed files are copied.
- Progress shows as a ring with a percentage and a file count, in the setup window,
  the popover, the dashboard and the menu-bar icon.
- The Mac is kept awake while a backup runs (the screen can still sleep).

**Files that change or already exist**
- Each file is copied to a temporary file first and moved into place only when the
  copy finished. A failed copy never replaces the previous good version.
- Kosha checks each file's size and date before and after copying it. If the file
  was saved during the copy, Kosha copies it once more. If it changes again, the
  previous backup copy stays in place, the file is listed in History ("it kept
  changing while Kosha copied it"), and it is copied on the next backup.
  This matters most for copies from another disk; a copy on the same disk is an
  instant clone, so a save can't land halfway through it.
- Kosha writes only inside its own backup folder in OneDrive. A file already there
  with the same name is the older backup of that file, and it is replaced as a new
  version, so OneDrive's version history keeps the earlier one.

**Disk space and unreadable files**
- Before copying, Kosha checks the free space on the disk that holds the OneDrive
  folder, but only when there is something to copy. Copies from another disk need
  their size plus 2 GB to spare; copies on the same disk need at least 512 MB free.
  If that isn't there, Kosha doesn't start and says how much it needs and how much
  is free. A scheduled backup that keeps failing the same way notifies once a day,
  not every hour.
- Copies on the same APFS disk start as clones that share storage with the original,
  so they take little extra space at first. Copies from another disk, such as an
  external drive, need their full size. "Free up space once OneDrive has uploaded a
  file" gives space back after upload.
- If the disk still fills during a backup, the files that couldn't be copied are
  listed with the reason.
- Files Kosha can't read are listed in History with the reason, and their folder
  shows "Needs attention".

**Folders that move or disappear**
- A folder that was moved, renamed or is on a drive that's unplugged shows
  "The folder is missing" and "Needs attention". Its backup in OneDrive is left as
  it is, and nothing in it is deleted.
- Kosha doesn't follow a moved folder. Add it again from its new place in
  Settings › Folders.
- A folder that is already inside OneDrive is skipped, since OneDrive syncs it. A
  folder that contains the OneDrive folder is refused.

**Skipped files and size limits**
- Skipped with the reason in the log: files over 250 GB and paths over 400
  characters (OneDrive's limits), names OneDrive doesn't allow, Office lock files
  (~$), and apps (.app), which are reinstalled rather than restored.
- Skipped by default and editable in Settings › General: .DS_Store, temporary files
  and similar clutter, and the Photos library (`*.photoslibrary`). The Photos library
  is a live database that can come back damaged if copied while Photos is open;
  iCloud Photos or Time Machine backs it up properly. Remove the line to include it.
  Hidden files can be skipped too.
- Other packages, such as a Photos or Final Cut library, are copied file by file.
- Files open in an app are copied as they are on disk at that moment. Not yet: no
  snapshot, so a database an app is writing to can be caught half-saved. Quit the
  app first for those.

**Checking the backup**
- Every backup has a log with counts per folder (seen, copied, unchanged, skipped,
  failed, removed) and the files that couldn't be copied, with the reason.
- The dashboard shows each folder's files copied and anything that needs attention.
- Not yet: no checksum comparison after copying. Kosha relies on the copy finishing
  without an error and on size and date matching on the next run.

**Restoring**
- Pick one file, several files or whole folders from the backup.
- Choose where they go: a new dated folder in Kosha Restore in your home folder,
  or any folder you pick (outside Kosha's backup).
- Nothing is overwritten. If a name is taken, the restored copy gets a number:
  "Report.pdf" becomes "Report 2.pdf".
- Files that are online-only in OneDrive download first.
- Restoring straight over the original isn't offered, on purpose: it would replace
  the current file with no way back.

**Schedule**
- The next backup time shows in the popover, the dashboard and Settings › Schedule,
  in the Mac's local time. If you change time zone, the schedule follows the Mac.
- If the Mac is asleep or off at the scheduled time, the backup runs about a minute
  and a half after it wakes. Several missed times give one backup, not several.
- After a failed or stopped backup, Kosha waits an hour before trying again on its own.
- A date in the future, left by a Mac clock that was wrong or by an edited settings
  file, is ignored: the schedule counts from now instead, and a pause can't reach
  more than two days ahead (except "Until I resume").

**OneDrive readiness**
- Kosha stops with a clear message when the OneDrive folder is missing, and warns
  when the OneDrive app isn't running (files still copy and upload once it opens).
- It won't back up into SharePoint or shared libraries, or into a backup folder that
  is a link to somewhere else.
- Not yet: Kosha can't tell when OneDrive is signed out, paused or stuck while its
  folder is still there. Copied files wait safely in the folder until OneDrive
  uploads them. Check the OneDrive icon in the menu bar for sync problems.

**Privacy and what Kosha keeps**
- Kosha never asks for your Microsoft password and has no network code. It copies
  files on this Mac and nothing else. (The only link it opens is Microsoft's OneDrive
  download page, in your browser, when you click it.)
- Settings and the last 200 backups: ~/Library/Application Support/Kosha.
- Logs, the last 100 backups: ~/Library/Logs/Kosha. Each starts with the settings in
  effect (folders, OneDrive folder, backup folder, what happens to deleted files,
  schedule), then counts, file paths and error messages. They never hold file contents.
- ~/Library/Logs/Kosha/changes.log records, with the date, each change that decides
  what is backed up or removed: the deleted-files rule, the OneDrive folder, the
  backup folder, folders added, removed or switched off, and taking over a backup
  folder from another Mac.
- Notifications give counts and short messages, for example "Copied 12 changed
  files." A failure message can name a folder.
- History › Clear History removes the list. The log files stay in ~/Library/Logs/Kosha
  until you delete them.

## What it looks like (1.1)

- **Menu-bar companion.** The icon is a folder with a check when everything is
  current, a ring that fills while copying, a "!" when a folder needs attention,
  and pause bars while paused. Click it for a popover: "Everything's up to date",
  each folder's status, the next scheduled backup, Back Up Now, Settings and Pause.
- **First-run setup.** Choose folders (with their sizes), choose a schedule
  (every day is suggested; hourly and weekly too), check where the backup goes
  (the OneDrive folder on this Mac; the OneDrive app uploads), then start the
  first copy and watch it finish.
- **Dashboard** (from the popover's … menu). One card per folder with its last
  backup, files copied and status, the next run, and Back Up Now. History is next
  to it.
- **Settings**: General, Folders, Schedule (with "Run when I'm on battery" and the
  backup location), About.

## First run

1. Sign in to the OneDrive app with your work account. Kosha picks the work
   OneDrive folder by itself (Folders page to change it).
2. Check the five folders under Folders, then click **Back Up Now**.
3. macOS asks once each for Desktop, Documents and Downloads, and once for
   files managed by OneDrive. Allow all of them.
4. Turn on **Open Kosha when I log in** in Settings. Scheduled backups run
   only while Kosha is open (daily at 1 PM by default).

## How it works

- Unchanged files (same size and modification date) are skipped, so later
  backups take seconds.
- Each copy goes to a staging folder first and then moves into OneDrive in one
  step, so OneDrive never uploads half a file. On the same APFS disk the copy is
  a clone and uses almost no extra space until the original changes.
- Files OneDrive refuses (names with `" * : < > ? \ |`, `desktop.ini`, `~$` lock
  files, paths over 400 characters, files over 250 GB) and shortcuts (symbolic
  links) are skipped and listed in History. Apps (`.app` bundles) count as one
  skipped item each: reinstall them rather than restoring from a backup.
- Deleted files stay in the backup by default. With **Remove it from the backup
  too**, they are removed and land in the OneDrive recycle bin. Kosha refuses to
  remove anything when a folder could not be read fully, or when more than half
  of a folder's backup would go.
- **Free up space** asks OneDrive to make uploaded backup files online-only.
- **Restore** copies files out of the backup into `~/Kosha Restore/<date>`; it
  never writes over your current files.
- Desktop or Documents already synced by OneDrive's own folder backup are left
  to OneDrive and noted.
- Shared SharePoint libraries (`OneDrive-SharedLibraries-…`) are never offered
  or accepted as the destination: colleagues could open your files there.
- Each install writes a `.kosha-owner` marker into its Mac's backup folder. A
  second Mac with the same folder name is stopped instead of overwriting the
  first. After reinstalling Kosha, click **Take Over** on the Overview.
- Every file removed by mirror deletion is listed in History and the run log.
- A damaged settings file is kept as `plan-<date>.json.broken` rather than
  written over.

Created by arcmac.app · support@arcmac.app
