# Phone Photo Backup: connection options

Phone Photo Backup can reach the phone in four ways, chosen under **Connection** in the main
window. Three use **MTP** (Media Transfer Protocol), which is what the phone offers when you pick
**File transfer** in its USB notification. The fourth, **ADB**, uses Android's developer connection
instead.

Every option copies the same files to the same backup folder and uses the same backup index.
You can switch between them at any time, and files already backed up are never copied twice.

## At a glance

| Option | Phone setting | Works on | Copy speed* | Verify speed* | Extra software |
|---|---|---|---|---|---|
| **Direct MTP** (recommended) | File transfer | Linux, macOS | about 29 MB/s | about 26 MB/s | `mtphelper` (included) and libusb |
| **MTP** | File transfer | Linux | about 8 MB/s | about 6 MB/s | gvfs-mtp and libmtp (Fedora desktop) |
| **go-mtpfs** | File transfer | Linux | about 6.7 MB/s | about 7 MB/s | `go-mtpfs` (included), libusb, fuse3 |
| **ADB** | USB debugging (developer options) | Linux, macOS | not measured | fast (the phone checks itself) | android-tools (`adb`) |

\* Measured on 14 Dec 2026 with an Android phone in a Fedora VirtualBox VM, copying the
Movies folder (140 files, 893 MB). Speeds on a real PC are usually the same or better.
A full 23 GB backup takes roughly 15 minutes with Direct MTP and about 50 minutes with MTP.

---

## Direct MTP (OpenMTP-style), recommended

**What it is:** the app's own MTP client. A small helper program, `mtphelper`, talks MTP to the
phone directly over USB through libusb. It's built on the same MTP engine (the `mtp` package of
go-mtpfs, BSD licence) that OpenMTP's library is based on.

**How it works:**
- **Find Phone** first releases the phone from the desktop's own MTP handling (only one program
  can use the phone's MTP connection at a time), then asks the phone for its name and storage.
- The scan lists each folder with `mtphelper list`.
- The whole copy runs in **one** MTP session with `mtphelper pull`. The app follows its output
  live, so progress, the log and the backup index update as each file finishes.
- Each file is written as `name.partial`, checked for size, given the phone's date, then renamed.

**Drop-outs:** if nothing happens for 5 minutes the helper is stopped, the app waits for the
phone to come back, and copies whatever didn't arrive. This repeats for up to 3 rounds.

**Good:** by far the fastest. Needs no FUSE, GVFS or macFUSE. Works the same on Linux and macOS.

**Watch out for:**
- The scan starts slowly on big folders, because MTP asks for each file's details one at a time
  (DCIM with about 3800 files takes about 90 seconds). Copying then runs at full speed.
- While Direct MTP is using the phone, it doesn't appear in the Files app. To get it back there,
  choose **MTP** and click **Find Phone**, or unplug and replug the phone.
- **macOS:** `mtphelper` must be built once on a Mac (see the main README). Homebrew's `libusb`
  must be installed. Quit Android File Transfer or OpenMTP first, because they hold on to the phone.

**Choose...** (next to Phone folders) shows the phone's folders and what is inside each one.

---

## MTP (desktop / GVFS)

**What it is:** the phone as Fedora's desktop sees it: the same connection the Files app uses
(GNOME's GVFS with libmtp). The phone appears as a folder under
`/run/user/1000/gvfs/mtp:host=<phone name>...`.

**How it works:**
- **Find Phone** mounts the phone with `gio mount` if needed.
- The scan uses `find` on the mounted phone, and each file is copied with `cp`.
- Each copy has a time limit (2 minutes plus 1 second per MB), so a stalled transfer is
  stopped and retried instead of hanging.

**Drop-outs:** the app checks the phone is still answering, remounts it if needed, and retries
the file.

**Good:** standard Fedora packages, nothing extra to install, and the phone stays visible in the
Files app. It copied the first full backup on the main machine with no drop-outs.

**Watch out for:** about 3.5 times slower than Direct MTP. GVFS can sometimes pause for a while
("lock up") and then carry on. Linux only (not offered on macOS).

**Choose...** (next to Phone folders) shows the phone's folders and what is inside each one; the first look in a big folder can take a minute.

---

## go-mtpfs

**What it is:** a separate program (`go-mtpfs`, by Han-Wen Nienhuys) that talks MTP to the phone
over USB and presents it as an ordinary folder using FUSE. It's included in the build folder.

**How it works:**
- **Find Phone** releases the phone from GVFS and starts go-mtpfs. The phone's storage appears
  at `/run/user/<your user id>/phonephotobackup-phone`, with a log file
  `phonephotobackup-phone.log` beside it.
- From then on the scan and copy work exactly as for MTP (`find` and `cp`).
- When the app closes, go-mtpfs is stopped and the folder is removed.

**Drop-outs:** if the phone stops answering, go-mtpfs is restarted and the file retried.

**Good:** doesn't depend on GVFS. A useful fallback if both GVFS and Direct MTP misbehave on a
particular machine.

**Watch out for:** the slowest of the three here. Needs `fuse3` and `libusb1`, which Fedora
normally has. Linux only. While it's in use, the phone doesn't appear in the Files app.

---

## ADB (USB debugging)

**What it is:** not MTP at all. ADB is Android's developer connection, used here through the
`adb` command (Fedora package `android-tools`, or Homebrew `android-platform-tools` on macOS).

**How it works:** the scan runs `find` and `stat` on the phone itself, each file is copied with
`adb pull -a` (which keeps its date), and Verify has the phone work out each file's SHA-256
checksum, so nothing has to cross the cable.

**Good:** generally very reliable, and the fastest way to Verify. Works on Linux and macOS.

**Watch out for:** you must turn on **Developer options** and **USB debugging** on the phone,
and allow the computer when the phone asks. **Help › ADB Setup Instructions...** has the steps.
Not tested with this phone yet.

---

## Verify Backup and the connection options

**Verify Backup** reads each backed-up file again and checks it against the phone:

| Option | How Verify checks |
|---|---|
| Direct MTP | `mtphelper verify` compares each file byte by byte as it reads it, in one session |
| MTP / go-mtpfs | `cmp` compares the phone's file with the backup copy byte by byte |
| ADB | the phone and the computer each work out a SHA-256 checksum, and the two are compared |

Files that differ are listed as **DIFFERENT** and are copied again at the next backup.
**Compare Folders...** doesn't use the phone at all, so it works the same whichever option is selected.

## Which should I use?

1. **Direct MTP** for everyday backups: fastest, no developer options needed.
2. **MTP** if Direct MTP can't open the phone on a particular machine, or if you want the phone
   to stay visible in the Files app.
3. **go-mtpfs** as a fallback if both of those give trouble.
4. **ADB** only if you're happy to turn on developer options; it's the most robust over long
   transfers.

## Troubleshooting (all options)

- **Phone not found:** unlock the phone and choose **File transfer** in its USB notification
  (or allow USB debugging for ADB), then click **Find Phone**.
- **"No MTP devices found" for Direct MTP or go-mtpfs:** another program is holding the phone.
  Close the Files app window showing the phone, OpenMTP or Android File Transfer, then try again.
- **In the VirtualBox VM:** the phone must be ticked under **Devices › USB**. If the VM goes to
  sleep, its USB can stop working until the VM is restarted, so turn off automatic suspend.
- **On any computer:** turn off automatic suspend for long backups. Sleep interrupts USB.
- **Details of the last run:** `~/PhonePhotoBackup/last-run.log`.
