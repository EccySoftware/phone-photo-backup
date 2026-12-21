#!/bin/bash
# Writes docs/THIRD-PARTY-LICENSES.txt: the licence texts of the open-source code built into the
# bundled helper programs (mtphelper and go-mtpfs). Their BSD licences require these texts to go
# with any copy of the programs that is given to someone else; tools/package.sh installs the file.
# Run it again after changing the Go modules (tools/mtphelper/go.mod).
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$HERE/docs/THIRD-PARTY-LICENSES.txt"
MOD="$(go env GOMODCACHE)"
TP="$HERE/tools/mtphelper/third_party/go-mtpfs"
# Go's licence: in GOROOT for go.dev downloads, in /usr/share/licenses on Fedora's golang package
GOLIC="$(go env GOROOT)/LICENSE"
[ -f "$GOLIC" ] || GOLIC=/usr/share/licenses/golang/LICENSE

# name | used in | licence file
PARTS=(
  "go-mtpfs v1.0.1 (github.com/hanwen/go-mtpfs), with two small changes (see below)|mtphelper (Direct MTP) and go-mtpfs|$TP/LICENSE"
  "usb (github.com/hanwen/usb)|mtphelper and go-mtpfs|$MOD/github.com/hanwen/usb@v0.0.0-20141217151552-69aee4530ac7/LICENSE"
  "go-fuse v2.11.0 (github.com/hanwen/go-fuse)|go-mtpfs|$MOD/github.com/hanwen/go-fuse/v2@v2.11.0/LICENSE"
  "golang.org/x/sys v0.28.0|go-mtpfs|$MOD/golang.org/x/sys@v0.28.0/LICENSE"
  "The Go programming language: runtime and standard library (go.dev)|mtphelper and go-mtpfs|$GOLIC"
)

{
  echo "Phone Photo Backup: third-party software licences"
  echo "=================================================="
  echo
  echo "The helper programs installed with Phone Photo Backup (mtphelper, used by the Direct MTP"
  echo "connection, and go-mtpfs) are built from the open-source software listed below. Each part is"
  echo "used under its own licence, which is reproduced here in full."
  echo
  echo "Changes made to go-mtpfs: in mtp/mtp.go, bulkWrite no longer sends an extra zero-length USB"
  echo "packet after a short request whose data fitted in its first packet (the phone never read it,"
  echo "so every such request waited for the 10-second USB timeout). In mtp/encoding.go, decodeTime"
  echo "reads a date without a time zone as local time instead of UTC."
  echo
  echo "The helpers also use libusb (LGPL 2.1 or later) and, for go-mtpfs, FUSE, which are not"
  echo "included: they are the copies installed by the operating system."
  echo
  for p in "${PARTS[@]}"; do
    IFS='|' read -r name used file <<<"$p"
    [ -f "$file" ] || { echo "Missing licence file: $file" >&2; exit 1; }
    echo "------------------------------------------------------------------------------"
    echo "$name"
    echo "Used in: $used"
    echo "------------------------------------------------------------------------------"
    echo
    sed 's#^// \{0,1\}##' "$file"
    echo
  done
} > "$OUT"
echo "Wrote $OUT"
