# third_party/go-mtpfs

A copy of github.com/hanwen/go-mtpfs v1.0.1 (New BSD License, Copyright 2012 Google Inc.; see LICENSE),
used by mtphelper through the `replace` line in ../go.mod.

One change, in mtp/mtp.go `bulkWrite` (marked "Pixel Photo Backup patch"): no zero-length packet after
a data phase that fitted entirely in the header packet. Upstream sent one, the phone never read it,
and every small outgoing request (SendObjectInfo, a rename) waited the full 10 s USB timeout.

tools/bin/go-mtpfs is also built from this copy (same fix: sending a file over go-mtpfs went from
~20 s to ~1 s each):

    cd tools/mtphelper/third_party/go-mtpfs && go build -trimpath -ldflags='-s -w' -o ../../../bin/go-mtpfs .
