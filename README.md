# Phone Photo Backup (Xojo, Linux)

Copies photos and videos, and any other files you choose, from an Android phone to a folder on a
Linux computer over a USB cable. Only new or changed files are copied, the copies can be checked
against the phone, and **Restore** puts missing files back on the phone.

## What it can copy, and what it can't

It copies *files*: the photos, videos, documents and other files you can see in the phone's Files
app. That makes it more than a photo backup. It is not a full backup of an Android phone, though.

**It can copy**

* **Photos and videos**, from the camera folder (DCIM), Pictures, Movies and any other folder you
  choose.
* **Single files you pick** in **Choose...**, such as a document or a password-manager file. They are
  copied with every backup. For a file whose name has a date or number in it, you can also include
  newer copies with a similar name. See [Choosing phone folders](#choosing-phone-folders).
* **Every file in a folder**, of any type, if you untick *Only photos and videos*.
* **Any of these back to the phone.** Restore is not limited to photos: it sends back whatever is in
  the backup folder you choose and missing from the phone.

**It can't copy**

* **What apps keep to themselves**: contacts, text messages, call history, chats (for example
  WhatsApp), app settings and saved games. Android does not let a program on a computer reach these
  over a USB cable. Use Google's own backup, or each app's backup, for them.
* **The apps themselves.** They are installed again from Google Play.
* **The `Android` folder**, which holds apps' working data. It is left out when the whole phone is
  scanned, because copying it back could confuse the apps.
* **Hidden files and folders**, whose names start with a dot, such as thumbnail caches and the
  phone's recycle bin.

A file put back on the phone, such as a password-manager file, is just a file again: the app may need
you to open or import it.

## Connecting and building

Four ways to connect, chosen under *Connection*: **Direct MTP** (built in), **MTP** through the
desktop's GVFS, **go-mtpfs** (all three use the phone's File transfer mode) or **ADB** (USB
debugging). Optionally, files deleted on the phone are removed from the backup (or moved to
`_Removed`). The window title and Help › About show the version and build time.

Open `PhonePhotoBackup.xojo_project` in Xojo 2025r2 (text project format). Build with
`tools/build.sh`: it drives the Xojo 2025r2 IDE over its scripting socket, so no clicks are needed.

See [docs/Connection-options.md](docs/Connection-options.md) for what each connection option does and which to use.

## How it works

* GNOME's GVFS (`gvfs-mtp`, uses libmtp) mounts the phone at
  `/run/user/<uid>/gvfs/mtp:host=<phone name>/Internal shared storage`.
  The app finds it there, or asks GVFS to mount it (**Find Phone** runs `gio mount`).
* The folders you list (default `DCIM, Pictures, Movies`) are scanned recursively.
  Hidden items (`.thumbnails`, `.trashed-*`, `.pending-*`) are skipped.
* The backup folder keeps an index file, `.phone-backup-index.tsv`, with the size and
  modification time of every file copied. A file is copied when it is new, its size or
  date changed, or it is missing from the backup. Files already in the backup with the
  same size are added to the index without copying them again.
* Copies go to `name.partial` first and are renamed when complete. The file's date is
  set to match the phone's.
* Phones give file dates on their own clock, with no time zone, so they are read as this computer's
  local time. (Before version 1.1.4, Direct MTP and go-mtpfs read them as UTC, which made summer dates
  an hour late in the UK. A backup made then is corrected by the next backup: files whose date is out
  by whole hours, with the same size, just get the right date and are not copied again.)

## go-mtpfs method (Linux)

go-mtpfs talks MTP to the phone over USB itself (via libusb), the same kind of engine as OpenMTP,
instead of going through GVFS and libmtp. The phone only needs **File transfer** mode.

* `tools/build.sh` copies `tools/bin/go-mtpfs` next to the built program, so the main machine
  only needs `libusb1` and `fuse3` (normally already installed on Fedora).
* To rebuild go-mtpfs: `sudo dnf install golang gcc libusb1-devel`, then
  `GOBIN=$PWD/tools/bin go install github.com/hanwen/go-mtpfs@latest` (v1.0.1 used).
* **Find Phone** in this mode releases the phone from GVFS (`gio mount -u`) and mounts it at
  `/run/user/<uid>/phonephotobackup-phone` (log in `phonephotobackup-phone.log` beside it).
  If the connection drops during a backup, go-mtpfs is restarted. The mount is removed when
  the app closes.

## Direct MTP method

The closest match to OpenMTP: `tools/mtphelper` is a small Go program built on the `mtp` package of
go-mtpfs (New BSD License), the engine OpenMTP's go-mtpx library is based on. It talks MTP over USB
through libusb, with no GVFS or FUSE. The app runs it to list folders (`mtphelper list`)
and copies files in batches of 25 per MTP session (`mtphelper pull`); failed files are retried
one at a time. The phone is first released from GVFS and go-mtpfs.

* Build it: `cd tools/mtphelper && go build -o ../bin/mtphelper .` (needs golang, gcc, libusb1-devel).
  `tools/build.sh` copies it next to the built program.
* Licences: mtphelper and the bundled go-mtpfs are built from a slightly patched copy of go-mtpfs in
  `tools/mtphelper/third_party` (see its README). Their BSD licence texts are collected in
  `docs/THIRD-PARTY-LICENSES.txt` (made by `tools/make-licenses.sh`; run it again after changing the
  Go modules), and `tools/package.sh` installs that file with the program.

## Choosing phone folders

The default folders are `DCIM, Pictures, Movies`. **Choose...** opens a window with the
phone's folders, what is inside each one, and the list of folders to back up (Add, Remove, Defaults).
A folder already covered by one in the list isn't added twice, and folders inside other listed
folders are skipped when the backup runs. Removing a folder from the list keeps its backed-up files.

**First remove, then add.** To change the list, first remove any files/folders you do not require from
*Will be backed up*: select them and click **Remove**. Then add the files/folders you want. This matters most for
part of a folder: to back up `DCIM/Camera` but not the rest of `DCIM`, remove `DCIM` first, then
find `DCIM/Camera` on the left and click **Add**. While `DCIM` is still in the list, `DCIM/Camera`
is already part of it, so it can't be added (the window says so).

**Single files:** in the same window, click a file on the right, then **Add File**. If it is not a photo or
video the program says so and asks first; it is then copied with every backup even when "photos and videos
only" is ticked. For a name with a date in it, **Add Newer Copies Too** adds a pattern such as
`Notes_*.db`. In the Phone folders box these appear as `file:Download/Notes_*.db`. Older
copies in the backup are never removed, and the log says if a listed file is not on the phone. The backup
folder is not encrypted, so keep it somewhere safe if it holds private files.

## ADB method

ADB is usually faster and more reliable than MTP. In the app, **ADB Setup Help...**
(also Help › ADB Setup Instructions...) shows these steps and the current status:

1. Install ADB: `sudo dnf install android-tools` (Fedora) or `sudo apt install adb` (Ubuntu, Debian, Mint).
2. Phone: Settings › About phone, tap **Build number** 7 times.
3. Settings › System › Developer options, turn on **USB debugging**.
4. Connect, unlock, and on "Allow USB debugging?" tick *Always allow* and tap **Allow**.
5. VirtualBox: re-tick the phone under Devices › USB (its USB ID changes), or add a
   USB filter for vendor ID `18d1`.
6. Choose **ADB** under Connection and click **Find Phone**.

Files are listed with one `find`/`stat` command on the phone and copied with
`adb pull -a`. ADB uses the same folders (under `/sdcard`), backup folder and index as
MTP, so files already backed up over MTP should not be copied again.

## Verify Backup

**Verify Backup** checks that the backup really matches the phone. Each file already in the backup
is read back from the phone and compared with the backup copy. Nothing is copied or deleted. It reads
everything again, so it takes about as long as a full backup.

* MTP and go-mtpfs: byte-for-byte compare (`cmp`) straight from the mounted phone.
* Direct MTP: `mtphelper verify` compares while it reads, in one MTP session.
* ADB: the phone works out a SHA-256 checksum itself (`adb shell sha256sum`), so files don't cross the cable.

Files that differ are listed in the log as DIFFERENT and are copied again at the next backup.
Files that couldn't be checked (for example after a drop-out) are listed too; run Verify again.
Files on the phone that aren't backed up yet are counted but not checked.

## Compare Folders

**Compare Folders...** checks one folder against another on this computer, byte for byte, without the
phone. Use it to check a copy of the backup (for example on an external drive), or to compare
this backup with one made another way. Choose the *original* first, then the *copy*.

* Files at the same path are compared byte for byte: identical, DIFFERENT, or DIFFERENT SIZE.
* A file not at the same path is looked for anywhere in the copy, under any name, by size and
  then by contents. A match is reported as FOUND ELSEWHERE.
* What's left is MISSING IN COPY (in the original, nowhere in the copy) or EXTRA IN COPY.
* The backup index and half-copied `.partial` files are ignored. Nothing is changed.

Swap the two folders to see the other direction. For example, with the old backup as the
original, MISSING IN COPY lists what the old backup has that the new one doesn't.

## Handling drop-outs

MTP on Linux can drop the connection mid-transfer. The app:

* retries a failed file up to 3 times, waiting for the phone and re-running `gio mount`;
* saves the index every 20 files, so the next run continues where it stopped;
* **never deletes anything** from the backup if there were read or copy errors, the
  connection was lost, or a phone folder appeared empty (which is what a locked phone looks like).

## Phone setup

1. Plug in the phone and **unlock it**.
2. Tap the "Charging this device via USB" notification and choose **File transfer**.
3. Keep the screen unlocked during the first large backup. Settings › Display › Screen timeout
   helps, or turn on Developer options › Stay awake while charging.

## Linux packages (Fedora)

Needed (the .rpm and .deb install them): `gvfs-mtp`, `libmtp`.

Optional:

* `sudo dnf install libmtp-examples`: adds `mtp-detect` and `mtp-files` for troubleshooting.
* `sudo dnf install android-tools`: adds `adb`, which can be used instead of MTP if MTP
  proves unreliable (needs USB debugging turned on in the phone's Developer options).

Not needed: jmtpfs, simple-mtpfs, go-mtpfs (other FUSE MTP mounters).

## Packages (RPM and DEB)

`tools/package.sh` turns the current Linux build into installable packages in `dist/`
(run `tools/build.sh` first):

* **RPM** for Fedora: needs `sudo dnf install rpm-build` once. Install with
  `sudo dnf install ./dist/phonephotobackup-<version>-1.<dist>.x86_64.rpm`.
* **DEB** for Debian, Ubuntu or Mint: install with `sudo apt install ./dist/phonephotobackup_<version>-1_amd64.deb`.

Either one installs the program, `mtphelper`, `go-mtpfs` and the READMEs in `/opt/phonephotobackup`,
a `phonephotobackup` command, and a *Phone Photo Backup* entry in the applications menu. It also
pulls in what the app needs: gtk3, libusb, libunwind, gvfs-mtp, libmtp (which gives you USB access to the
phone without root), fuse3 and the standard tools. `adb` is suggested but optional.
Settings and logs stay in `~/PhonePhotoBackup`, so they survive reinstalling.

## Tips

* Run with **Preview only** ticked first to see what would be copied or removed.
* Use a USB-C port directly on the PC with a good data cable. Hubs and long cables are
  a common cause of MTP drop-outs.
* Only one program can hold the MTP connection. Close file managers or photo importers
  (Shotwell, gThumb, digiKam) that may grab the phone.

## Licence

Phone Photo Backup is free software under the MIT licence (see `LICENSE`): you may use, copy, change and
share it. **Use it at your own risk:** it comes with no warranty, so check that your photos are safely
backed up before you delete anything from your phone.

Parts that come with it under their own terms:

* `mtphelper` and `go-mtpfs` contain open-source code under BSD licences (`THIRD-PARTY-LICENSES.txt`).
* The libraries in `PhonePhotoBackup Libs` are the Xojo runtime, which belongs to Xojo, Inc. and is not
  covered by the MIT licence.

Android, Google Photos and Google Play are trademarks of Google LLC. This program is not made by, or connected with, Google. Other names are trademarks of their owners.

Problems and questions: https://github.com/EccySoftware/phone-photo-backup/issues, or email software@eccleston.com.
