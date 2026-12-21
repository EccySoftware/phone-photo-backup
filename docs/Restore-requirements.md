# Restore: requirements (not built yet)

Agreed 2026-12-17, while sorting some old phone backups with FolderMerge (`~/FolderMerge`).
Why: a family member was missing photographs they wanted back on their phone. The plan is to put them back
with PhonePhotoBackup once Restore exists.

FolderMerge stays a separate program. The only link is that Restore can read any folder,
including ones FolderMerge made (e.g. a merged photo folder on an external drive).

## What can be restored
- **Restore all**: everything in a backup folder that is not already on the phone.
- **Restore a folder**: e.g. `Pictures/2019` or `DCIM/Camera`.
- **Restore a file**: one or more individual photos or videos.
- Source: any folder (the app's own backup folder, or another folder such as a FolderMerge result).

## Safety rules
- **Preview first**: list what would go to the phone, how many files and GB, and every name clash.
- **Never delete anything on the phone.**
- **Check the phone's free space** before copying (keep a margin).
- **Verify every file after copying** (size at least; contents where the method allows) and retry on an
  MTP drop-out, the same way backups do. A failed file is reported, not left half-written:
  copy to a temporary name and rename when complete where the method allows it.
- **Use the backup index** (`.phone-backup-index.tsv`) together with a phone scan to know what the
  phone already has, so "restore all" does not send everything back again.

## Name clashes (a file with that name is already on the phone)
First compare the two:
- **Identical** → nothing to do. For a single file say so ("the phone's copy is identical to the backup").
- **Different** → show both side by side (size, date, a small preview). Flag **"phone copy looks
  cut short"** when a JPEG has no end marker (FF D9) in its last 64 KB, unless it ends in "SEFT"
  (Samsung) or is a motion photo (MotionPhoto / MicroVideo marker). This is the same check FolderMerge uses.

**Single-file restore**: usually done to fix a faulty picture, so **ask** instead of skipping:
**Replace** / **Keep both** (restore as `name (2).jpg`) / **Skip**.
- **Replace never deletes**: the phone's old copy is renamed (e.g. `name.old.jpg`) or moved into a
  `Replaced` folder on the phone, so a mistake can be undone. The user deletes those later.

**Folder / all restore**: one choice for all clashes, set in the preview:
Skip all · Keep both for all · Replace only where the phone's copy looks damaged · Ask for each one.
Identical files are always skipped without asking.

## Where restored files go, and dates
- Restore to the **same relative path** on the phone as in the backup (e.g. backup
  `Pictures/2019/x.jpg` → phone `Pictures/2019/x.jpg`). The next backup then finds the files already in
  the backup with the same size and only adds them to the index, so nothing is copied twice.
  The user plans to move year folders into `Pictures/` himself, like the existing `storage-0/1/2` folders.
- Google Photos and the gallery sort photos by the **date taken inside the file** (EXIF), so most photos
  land in the right year whatever their file date.
- Screenshots, WhatsApp images and many videos have no date inside and fall back on the **file's date**.
  - **MTP** (GVFS / go-mtpfs / Direct MTP): the phone usually gives a sent file today's date. Try setting
    the date in the MTP object info when sending (Direct MTP / mtphelper); check whether the phone keeps it.
  - **ADB** (optional only, because the user avoids developer mode): `adb push` then `touch` on the phone
    can set the original date, and a media scan makes the files show up straight away.
- After restoring, ask the phone to rescan (where the method allows) so new files appear in Google Photos.

## Connection methods
Restore must work over the **MTP methods** the app already has (GVFS MTP, go-mtpfs, Direct MTP).
ADB is an optional extra, not a requirement.

## Decisions (2026-12-18)
- **Direct MTP first.** Build and prove Restore on Direct MTP (mtphelper); GVFS / go-mtpfs follow later.
- **Replace renames, never deletes**: when a file is replaced (it already exists, or the phone's copy
  is damaged), the phone's old copy is renamed in place to `name.old.ext` (e.g. `x.old.jpg`), not moved
  to a `Replaced` folder. If `name.old.ext` already exists, use `name.old (2).ext`, and so on.

## Test results (2026-12-18, Direct MTP)
mtphelper now has `push`, `rename` and `free` (see the usage notes at the top of tools/mtphelper/main.go).
- **The phone keeps the date sent over MTP.** A JPEG and a PNG dated 2019-06-15 14:30 read back with that
  date in a new session. ADB is not needed for dates.
- `push` refuses a name that is already on the phone (`EXISTS`), creates missing folders, sends under a
  hidden `.name.pbtmp` name and renames only after the size matches. No `.pbtmp` leftovers.
- `rename` to `name.old.ext` works and refuses a name that is taken. Pushed and renamed files verify byte for byte.
- **Cable pulled mid-copy (3 GB file, 26 s in):** `ERR|…|LIBUSB_ERROR_NO_DEVICE`, nothing under the real
  name, and Android itself discarded the half-sent `.pbtmp` file. A pull right at the start of a send made the
  go-mtpfs library panic ("makeslice: len out of range"); mtphelper now catches any panic, prints
  `ERR|path|the connection to the phone was lost` and exits 3 (and `pull` removes its half-written local file).
- **Full 3 GB send:** 2 min 28 s (about 22 MB/s through the VM), then `verify` SAME byte for byte; date kept.
- Note for the Xojo side: with a single file, a drop-out still ends with exit 0 and an ERR line (as for `pull`),
  so the app must read the per-file lines, not just the exit code.
- **Google Photos and Files** showed the test photo and screenshot under **June 2019** (checked by the user),
  so restored files land in the right place on the timeline.

## Step 3: the restore planner (2026-12-18)
`RestoreJob` (a Thread, like BackupJob) works out what would go back to the phone; nothing is sent yet
(sending comes with the Restore window, step 4). Test it with:
`PhonePhotoBackup --selftest-restore=<log dir> --restore-source=<folder> [--restore-only=A,B/x.jpg] [--clashes=skip|keepboth|damaged|ask]`
(values may contain spaces; each ends at the next ` --`). It writes selftest.log in the log dir and quits.

How it decides, per file in the chosen part of the source folder:
- Hidden files/folders are skipped, and `_Removed/` is left out of "restore all" (those files were
  deleted on the phone on purpose); choose it explicitly to restore from it.
- **Same path on the phone, same size** → already there, skipped. (Size only: reading every photo back
  would take as long as restoring it.)
- **Same name and size anywhere else on the phone** (e.g. moved into `Pictures/2019`) → skipped and
  reported with where it is. This is why the planner lists the whole phone (Android/ and hidden folders
  excepted), and why the backup index is not needed: the phone itself is the up-to-date record.
- **Same path, different size** → a name clash. JPEGs on both sides get the cut-short check
  (`mtphelper check` on the phone, the same test in Xojo for the source). A damaged source copy with a
  fine phone copy is never sent. Otherwise the clash setting decides: skip / keep both (`name (2).jpg`) /
  replace only damaged phone copies (old copy renamed `name.old.jpg`) / ask.
- Free space: the total to send must leave 1 GB or 2% of the phone free, whichever is more.

Tested on the phone with a test source (new, moved, identical, clash, damaged source copy, hidden,
`_Removed`, a selection with a missing name): all sorted correctly, about 12 s per preview.
Not yet tested on the phone: "replace" (needs a damaged photo on the phone) and "ask" (needs the window).

Phone listing speed-up (mtphelper, helps backups too): folders are listed with one GetObjPropList request
per detail (name, type, size, date) instead of one GetObjectInfo per file: Pictures 34 s → 2.2 s,
whole phone 3 min 14 s → 9.7 s, output identical. Falls back to the old way if a phone refuses it
(`MTPHELPER_SLOWLIST=1` forces the old way). Note: never stop the helper with a short `timeout` mid-request:
it left the phone stuck until a USB reset.

## Step 4: the Restore window and sending (2026-12-18, version 1.1.4)

- **Restore to Phone...** button (and File menu item) in the main window opens `RestoreWindow`: choose the
  folder to restore from, everything or a list of folders/files, what to do with name clashes, then
  **Preview** (shows every file and what will happen to it; each clash can be changed to Replace / Keep
  Both / Skip, and **Compare...** shows the phone's copy and the backup copy side by side in
  `CompareWindow`), then **Restore to Phone**. The log is also written to `~/PhonePhotoBackup/last-restore.log`.
- Works with the main window's connection: Direct MTP (mtphelper), MTP (GVFS) and go-mtpfs. ADB is
  refused with a message. With GVFS and go-mtpfs the sent files get today's date (the window says so);
  Direct MTP keeps the original date.
- Sending: an old copy being replaced is renamed `name.old.ext` first; each file goes to a hidden
  `.name.pbtmp`, its size is checked, then it gets its real name (never over an existing file); up to 5
  rounds with reconnects; then every sent file is compared byte for byte.
- Self-test: `--selftest-restore=<logdir> --restore-source=<dir> [--method=direct|mtp|gomtpfs]
  [--clashes=skip|keepboth|damaged|ask] [--restore-only=a,b] [--restore-send]` (`--restore-send` really
  sends: only use a source whose files all lie under a test folder in `Download`).

Tested 2026-12-18 into a test folder in `Download` only:

| Connection | Test | Result |
|---|---|---|
| Direct MTP | 2 new files + damaged phone copy (clashes=damaged) | sent 3, old copy renamed `.old`, all byte-identical; screenshot and photo kept their 2019 dates |
| Direct MTP | same again | nothing sent (all "already on the phone") |
| Direct MTP | clashes=keepboth | sent as `clash-keep (2).jpg`, identical |
| GVFS | 2 new files, damaged copy replaced | sent, `.old` kept, identical; dates = today |
| go-mtpfs | 3 new files | sent, identical |
| Backup | preview of Movies, Direct MTP and go-mtpfs | unchanged: 140 files, 893.2 MB |

Problems found and fixed:

- **Every send took ~10 s extra (go-mtpfs library bug).** `bulkWrite` sent a zero-length USB packet after
  a small request whose data all fitted in the first packet (SendObjectInfo, rename); the phone never
  reads it, so each write waited the 10 s USB timeout. mtphelper and the bundled go-mtpfs are now built
  from a patched copy in `tools/mtphelper/third_party/go-mtpfs` (see its README). A small photo now takes
  ~0.2 s instead of ~20 s; go-mtpfs sends went from ~20 s to ~1 s.
- **GVFS listing found nothing** ("timeout cd ..." runs /usr/bin/cd in its own process): now `sh -c 'cd ..'`.
- **GVFS shows a renamed file under its old name** until the folder is listed again, so the send thought
  the name was taken: the folder is listed after a rename and before the "already there?" check.
- `MTPHELPER_DEBUG=1` makes mtphelper log every MTP request to stderr.

Still to look at:

- **Dates read from the phone are 1 hour out in summer.** The phone stores local wall-clock time and the
  helper reads it as UTC. Winter dates are right. This has always been so for backups too, so changing it
  needs care (it would change backed-up file dates); restore decides "same file" by name and size, so it
  is not affected.
- Reading the whole phone over GVFS takes ~3.5 minutes and over go-mtpfs ~1.7 minutes (Direct MTP ~10 s).
- The windows need the user's eyes (screenshots do not work from Claude): layout, Compare pictures.

### User test and fixes (2026-12-18 evening)

- User test (Direct MTP, a test folder): 2 sent with their 2019/2018 dates, 1 clash
  replaced (old copy kept as `clash-damaged.old (2).jpg`, since `.old.jpg` existed), 1 clash skipped and
  untouched; 3 of 3 identical.
- Fixed in the windows (controls made in code on Linux): list row height was 0 (rows invisible), the log
  was a one-line box, no scroll bars; window now resizable and opens as tall as the screen allows.
- New: double-click a row in the preview to see the picture (`PictureWindow`, with "Open in Usual
  Program" for videos); a clash row still opens Compare.
- Window test switches: `--show-restore=<folder> [--clashes=ask] [--show-compare] [--show-picture]`
  (opens the window and runs Preview; nothing is sent). Screenshots with `grim`.

### Phone folder box (2026-12-18)

- After the first real restore (a folder of 2017 photos) put 66 files at the phone's top level, the Restore
  window got a **Phone folder** box. Files go to `<phone folder>/<path inside the chosen folder>`.
  Empty = the same places (for a copy of the phone's own layout). **Suggest** (and choosing a folder)
  leaves it empty when the chosen folder has DCIM, Pictures, Download ... inside, else fills in
  `DCIM/Camera`, which Google Photos shows in its timeline (sorted by the date inside each photo).
- The preview's column is "Goes to (on the phone)", so the full phone path is shown before sending.
- `mtphelper move <storage>` (stdin `phonePath<TAB>destFolder`): MTP MoveObject, keeps the date,
  checks the file arrived; used to move those 66 files into a test folder in `Download`.
- Note: files without a date inside (ringtones, edited pictures) sort by the file's date, which is the
  date the file has in the backup folder (for that 2017 folder: mostly March 2021).

### Folder window (2026-12-19)

- `FolderPickWindow`, one window for two buttons. **Phone folder: Choose...** (replaces Suggest; a
  suggestion is still filled in when the source folder is chosen) browses the phone's folders and can add
  a new one; the new folder is only made on the phone when files are sent. **Add Folder...** shows only
  the folders inside the folder being restored from, and several can be selected.
- `mtphelper folders <storage> <folder>`: the folders directly inside one folder (`DIR|name`).
- Tested with Direct MTP (Up, new folder, choose, preview). With GVFS / go-mtpfs only the listing
  command was tested, on a local folder, not yet in the window with the phone.
- Window test switch: `--show-restore=<folder> --show-pick=phone|backup`.

### Folder window with contents, also for backup (2026-12-19)

- `FolderPickWindow` now shows folders on the left and what is inside the selected one on the right
  (names, sizes, dates, total; newest first). Double-click opens a folder or shows a picture (from the
  phone: copied to a temporary file, deleted when the picture is closed; videos are not fetched).
- The main window's **Add Folder...** uses it for every connection (it was a two-level menu or the
  system folder window); folders already in the list are marked, several can be chosen.
- Reads run in the background, one at a time. mtphelper is never stopped in the middle of a read: closing
  the window waits for it. `mtphelper browse <storage> <folder>` replaced `folders`; `dirs` is now unused.
- Tested with Direct MTP, GVFS and go-mtpfs. First look in Pictures: GVFS 47 s, go-mtpfs 22 s, Direct
  MTP about a second; Camera (3736 files) 4 s with Direct MTP. ADB is written but not tested.
- Window test switches: `--show-pick=main [--method=..] [--show-path=DCIM/Camera] [--show-view]`.
- The backup's window also has the list **Will be backed up** (Add, Remove, Defaults = DCIM, Pictures,
  Movies); it starts with the folders set now, and **Use These Folders** replaces the main window's list.
  Removing a folder never deletes its backed-up files, even with mirror deletions on (only folders still
  in the list are looked at). The main window's button is now called **Choose...**.
- **Single files in the backup list (2026-12-19):** `file:<path>` entries, `*` allowed in the name
  (`BackupJob.SourceFiles`, `MatchesPattern`). Copied whatever the type, after a "Not a Photo or Video"
  reminder. Mirror deletions never touch them. Copies checked with Direct MTP, GVFS and go-mtpfs; ADB not tested.
  Test switches: `--show-view-file=<name>`, `--selftest-copy=<dir> --mirror`.
- **New folder lost if clicked quickly: fixed (2026-12-19).** Add waited for a running read (Camera, ~4 s) and
  Choose meanwhile took the old folder. Now Add takes effect at once, a name typed but not added is used by
  Choose This Folder, and both buttons are off until the first list is there. The preview and the confirm box say when
  the phone folder is new or empty, and after sending the log says whether the folder is on the phone.
  Test switch: `--restore-to=<phone folder>` for `--selftest-restore` (always give it with `--restore-send`).
