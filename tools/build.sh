#!/bin/bash
# Build PhonePhotoBackup for Linux 64-bit without clicking anything in Xojo.
# Starts Xojo 2025r2 if needed, sends the build over the IDE's /tmp/XojoIDE socket,
# then closes the IDE it started and removes its leftover /tmp files.
# Usage: tools/build.sh [buildType]   (17 = Linux x86 64-bit, the default)
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$HERE/PhonePhotoBackup.xojo_project"
IDE="$HOME/xojo2025r2/Xojo"
BUILD_TYPE="${1:-17}"

stop_ide() {
  # Ask the IDE to quit through its scripting socket first: force-killing it repeatedly
  # makes Xojo show its License Agreement again on the next start.
  python3 -I -c '
import json, socket
s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect("/tmp/XojoIDE")
s.sendall(b"{\"protocol\":2}\x00"); s.sendall(json.dumps({"tag": "quit", "script": "QuitIDE(False)"}).encode() + b"\x00")
' 2>/dev/null
  for _ in $(seq 1 20); do pgrep -x Xojo >/dev/null || break; sleep 1; done
  pkill -x Xojo 2>/dev/null
  for _ in $(seq 1 10); do pgrep -x Xojo >/dev/null || break; sleep 1; done
  pkill -9 -x Xojo 2>/dev/null     # last resort: it sometimes lingers without a window
  sleep 1
  rm -f /tmp/XojoIDE
  for d in "/tmp/xojo scratch "*; do
    [ -d "$d" ] || continue
    kill -0 "${d##* }" 2>/dev/null || rm -rf -- "$d"
  done
}

# An IDE that is running but has no scripting socket can't be used: restart it
if pgrep -x Xojo >/dev/null && [ ! -S /tmp/XojoIDE ]; then stop_ide; fi

started=0
if ! pgrep -x Xojo >/dev/null; then
  rm -f /tmp/XojoIDE                      # stale socket from an IDE that was closed or killed
  (cd "$(dirname "$IDE")" && nohup "$IDE" >/dev/null 2>&1 &)
  started=1
  # wait until the IDE really accepts connections, then give it time to finish starting
  for _ in $(seq 1 90); do
    python3 -I -c 'import socket; s=socket.socket(socket.AF_UNIX); s.connect("/tmp/XojoIDE")' 2>/dev/null && break
    sleep 1
  done
  sleep 20
fi

# Stamp the build time into App.kBuildStamp so Help > About and the window title show which build this is
STAMP="$(date '+%Y-%m-%d %H:%M')"
python3 -I - "$HERE/App.xojo_code" "$STAMP" <<'PY'
import re, sys
path, stamp = sys.argv[1], sys.argv[2]
text = open(path).read()
new, n = re.subn(r'(Name = kBuildStamp, Type = String, Dynamic = False, Default = \\")[^"]*(")', lambda m: m.group(1) + stamp + m.group(2), text)
open(path, 'w').write(new)
print("Build stamp: " + stamp if n == 1 else "WARNING: build stamp not written")
PY

python3 -I "$HERE/tools/xojo_ide_build.py" "$PROJECT" "$BUILD_TYPE"

# Ship go-mtpfs with the Linux app so the main machine needs nothing extra installed
GOMTPFS="$HERE/tools/bin/go-mtpfs"
APPDIR="$HERE/Builds - PhonePhotoBackup/Linux 64 bit/PhonePhotoBackup"
if [ "$BUILD_TYPE" = 17 ] && [ -x "$GOMTPFS" ] && [ -d "$APPDIR" ]; then
  cp -p "$GOMTPFS" "$APPDIR/go-mtpfs" && echo "Copied go-mtpfs into the build"
fi
HELPER="$HERE/tools/bin/mtphelper"
if [ "$BUILD_TYPE" = 17 ] && [ -x "$HELPER" ] && [ -d "$APPDIR" ]; then
  cp -p "$HELPER" "$APPDIR/mtphelper" && echo "Copied mtphelper into the build"
fi
if [ "$BUILD_TYPE" = 17 ] && [ -d "$APPDIR" ]; then
  cp -p "$HERE/docs/Connection-options.md" "$APPDIR/README - Connection options.md" && echo "Copied the connection options README into the build"
fi

if [ "$started" = 1 ]; then stop_ide; fi
