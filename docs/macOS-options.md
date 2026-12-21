# Running Phone Photo Backup on macOS: connection options

*Written 14 December 2026.*

## macOS has no MTP support of its own

* **Google's Android File Transfer** was the usual Mac MTP tool, and Google has discontinued it.
* **OpenMTP** works well because it includes its own MTP engine (called "Kalam"), which talks
  to the phone over USB directly. It doesn't use anything built into macOS.
* **Image Capture** is the closest thing macOS has built in, through Apple's
  **ImageCaptureCore** framework. It uses **PTP** (Picture Transfer Protocol), which the phone
  offers when you choose **PTP** instead of **File transfer** in its USB notification. PTP gives
  access to camera photos and videos, roughly `DCIM` and `Pictures`, which covers what this
  app backs up.

## Options for a Mac build

1. **ADB on the Mac** (implemented). The app's ADB mode works the same on macOS.
   * Install Google's platform-tools on the Mac: `brew install android-platform-tools`
     (Homebrew), or install Android Studio's SDK platform-tools.
   * A Mac app started from Finder can't find programs installed with Homebrew through the usual
     search path, so the app looks for `adb` in `/opt/homebrew/bin`, `/usr/local/bin` and
     `~/Library/Android/sdk/platform-tools`.
   * The MTP option is hidden on Mac, because it relies on Linux's GVFS.
   * Phone setup is the same as on Linux: Developer options › USB debugging, then tap
     **Allow** on the phone.
2. **PTP through Apple's Image Capture.** This uses Apple's own framework, so it's the closest to
   "Apple's version". It needs no phone setup other than choosing PTP. It's much more work in
   Xojo, because ImageCaptureCore calls back into the app asynchronously and plain Xojo code
   can't easily handle that. The practical route is the paid **MBS Xojo plugin**
   (Monkeybread Software), which wraps Image Capture. This program does not use the MBS
   plugin.
3. **Real MTP on the Mac through libmtp.** libmtp is the same library Linux uses; on a Mac it
   would come from Homebrew (`brew install libmtp`). Xojo would call it directly, which is a lot
   of low-level code. Only worth it if PTP isn't enough.

## Building for macOS from Linux

* Tick **macOS** in Xojo's Build Settings. Xojo can build a Mac app from Linux if your license
  includes macOS.
* An app built this way isn't signed by Apple, so the first time it's opened the Mac will block it.
  Allow it under **System Settings › Privacy & Security** ("Open Anyway").

## PTP: decision deferred (14 December 2026)

PTP is on hold for now. When it's picked up again, the choices are:

* **gphoto2** (recommended): a free command-line PTP tool. Install it with
  `brew install gphoto2` on Mac or `sudo dnf install gphoto2` on Linux. It works on both,
  so it can be tested on the Linux PC. On a Mac, the system's own camera service
  (`ptpcamerad`) may have to be stopped first.
* **Buy the MBS plugin** and use Apple's Image Capture through it. Mac only.
* **Call ImageCaptureCore directly** from Xojo without a plugin. Free, but a lot of
  low-level code, Mac only, and it can only be tested on a Mac.
