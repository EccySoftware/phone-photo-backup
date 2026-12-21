#!/bin/bash
# Makes installable packages of the current Linux build:
#   dist/phonephotobackup-<version>-1.x86_64.rpm   (Fedora, needs: sudo dnf install rpm-build)
#   dist/phonephotobackup_<version>-1_amd64.deb     (Debian/Ubuntu/Mint; built with dpkg-deb, or ar+tar if missing)
#
# Installs to /opt/phonephotobackup, with a "phonephotobackup" command and a start-menu entry.
# Run tools/build.sh first. Usage: tools/package.sh [rpm|deb|all]
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
APPDIR="$HERE/Builds - PhonePhotoBackup/Linux 64 bit/PhonePhotoBackup"
DIST="$HERE/dist"
WHAT="${1:-all}"

for f in PhonePhotoBackup "PhonePhotoBackup Libs" mtphelper go-mtpfs "README - Connection options.md"; do
  [ -e "$APPDIR/$f" ] || { echo "Missing $APPDIR/$f: run tools/build.sh first"; exit 1; }
done
# The helpers' BSD licences must go with every copy given away (made by tools/make-licenses.sh)
LICENSES="$HERE/docs/THIRD-PARTY-LICENSES.txt"
[ -s "$LICENSES" ] || { echo "Missing $LICENSES: run tools/make-licenses.sh first"; exit 1; }

# Phone Photo Backup's own licence (MIT)
OWN_LICENSE="$HERE/LICENSE"
[ -s "$OWN_LICENSE" ] || { echo "Missing $OWN_LICENSE"; exit 1; }

# Version from the project file (MajorVersion.MinorVersion.SubVersion)
P="$HERE/PhonePhotoBackup.xojo_project"
VERSION="$(sed -n 's/^MajorVersion=//p' "$P").$(sed -n 's/^MinorVersion=//p' "$P").$(sed -n 's/^SubVersion=//p' "$P")"
RELEASE=1
echo "Packaging Phone Photo Backup $VERSION"

# ---------- the installed file tree, shared by both formats ----------
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ROOT="$STAGE/root"
mkdir -p "$ROOT/opt/phonephotobackup" "$ROOT/usr/bin" "$ROOT/usr/share/applications" "$ROOT/usr/share/doc/phonephotobackup"
cp -a "$APPDIR/." "$ROOT/opt/phonephotobackup/"
chmod 755 "$ROOT/opt/phonephotobackup/PhonePhotoBackup" "$ROOT/opt/phonephotobackup/mtphelper" "$ROOT/opt/phonephotobackup/go-mtpfs"
chmod 644 "$ROOT/opt/phonephotobackup/PhonePhotoBackup Libs/"* "$ROOT/opt/phonephotobackup/README - Connection options.md"
cp "$HERE/README.md" "$ROOT/usr/share/doc/phonephotobackup/README.md"
cp "$HERE/docs/Connection-options.md" "$ROOT/usr/share/doc/phonephotobackup/Connection-options.md"
for d in opt/phonephotobackup usr/share/doc/phonephotobackup; do install -m 644 "$OWN_LICENSE" "$ROOT/$d/LICENSE"; done
install -m 644 "$OWN_LICENSE" "$ROOT/usr/share/doc/phonephotobackup/copyright" # the name Debian looks for
# Next to the helper programs, and in the documentation folder
install -m 644 "$LICENSES" "$ROOT/opt/phonephotobackup/THIRD-PARTY-LICENSES.txt"
install -m 644 "$LICENSES" "$ROOT/usr/share/doc/phonephotobackup/THIRD-PARTY-LICENSES.txt"

cat > "$ROOT/usr/bin/phonephotobackup" <<'EOF'
#!/bin/sh
# Start Phone Photo Backup (installed in /opt/phonephotobackup)
exec /opt/phonephotobackup/PhonePhotoBackup "$@"
EOF
chmod 755 "$ROOT/usr/bin/phonephotobackup"

cat > "$ROOT/usr/share/applications/phonephotobackup.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Phone Photo Backup
GenericName=Phone Photo Backup
Comment=Back up photos and videos from an Android phone (MTP, Direct MTP, go-mtpfs or ADB)
Exec=phonephotobackup
Icon=camera-photo
Terminal=false
Categories=Graphics;Photography;
Keywords=android;phone;pixel;mtp;backup;photos;videos;
EOF

SUMMARY="Back up photos and videos from an Android phone to a folder"
DESCRIPTION="Copies new and changed photos and videos from an Android phone
over USB, optionally mirrors deletions, and can verify the backup against the phone and compare
two backup folders. Connections: Direct MTP (built-in, OpenMTP-style), desktop MTP (GVFS),
go-mtpfs (FUSE) and ADB."
mkdir -p "$DIST"

# ---------- RPM ----------
if [ "$WHAT" = all ] || [ "$WHAT" = rpm ]; then
  if ! command -v rpmbuild >/dev/null; then
    echo "RPM skipped: rpmbuild is not installed. Install it with:  sudo dnf install rpm-build"
  else
    TOP="$STAGE/rpmbuild"
    mkdir -p "$TOP"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
    cat > "$TOP/SPECS/phonephotobackup.spec" <<EOF
# Prebuilt Xojo app: no compiling, no debug info, no automatic library scanning
# (its bundled Xojo libraries must not be offered to other packages).
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none
AutoReqProv: no

Name:           phonephotobackup
Version:        $VERSION
Release:        $RELEASE%{?dist}
Summary:        $SUMMARY
# MIT: the program. BSD: the helpers. The Xojo runtime libraries come under Xojo's own terms.
License:        MIT AND BSD-3-Clause AND LicenseRef-Xojo-Runtime
URL:            https://eccysoftware.github.io/phone-photo-backup/
ExclusiveArch:  x86_64

# Libraries the program and its helpers load
Requires:       gtk3
Requires:       glib2
Requires:       libunwind
Requires:       libusb1
# Programs it runs
Requires:       gvfs-mtp
Requires:       libmtp
Requires:       fuse3
Requires:       util-linux
Requires:       procps-ng
Requires:       coreutils
Requires:       findutils
Requires:       diffutils
# Only needed for the ADB connection
Suggests:       android-tools

%description
$DESCRIPTION

%install
cp -a "$ROOT/." %{buildroot}/

%files
/opt/phonephotobackup
/usr/bin/phonephotobackup
/usr/share/applications/phonephotobackup.desktop
%doc /usr/share/doc/phonephotobackup

%changelog
* $(LC_ALL=C date '+%a %b %d %Y') EccySoftware <software@eccleston.com> - $VERSION-$RELEASE
- Build of Phone Photo Backup $VERSION
EOF
    rpmbuild --quiet --define "_topdir $TOP" -bb "$TOP/SPECS/phonephotobackup.spec"
    cp "$TOP"/RPMS/x86_64/*.rpm "$DIST/"
    echo "Made $(ls "$DIST"/phonephotobackup-"$VERSION"-*.rpm)"
  fi
fi

# ---------- DEB ----------
if [ "$WHAT" = all ] || [ "$WHAT" = deb ]; then
  DEB="$DIST/phonephotobackup_${VERSION}-${RELEASE}_amd64.deb"
  CTRL="$STAGE/control"
  mkdir -p "$CTRL"
  SIZE_KB=$(du -sk "$ROOT" | cut -f1)
  {
    echo "Package: phonephotobackup"
    echo "Version: ${VERSION}-${RELEASE}"
    echo "Architecture: amd64"
    echo "Maintainer: EccySoftware <software@eccleston.com>"
    echo "Installed-Size: $SIZE_KB"
    echo "Homepage: https://eccysoftware.github.io/phone-photo-backup/"
    echo "Section: utils"
    echo "Priority: optional"
    # t64 names are used by Debian 13 / Ubuntu 24.04 and later; older releases use the plain names
    echo "Depends: libgtk-3-0t64 | libgtk-3-0, libglib2.0-bin, libunwind8, libusb-1.0-0, gvfs-backends, libmtp-runtime | libmtp-common, fuse3, util-linux, procps, coreutils, findutils, diffutils"
    echo "Suggests: adb"
    echo "Description: $SUMMARY"
    echo "$DESCRIPTION" | sed 's/^/ /'
  } > "$CTRL/control"
  (cd "$ROOT" && find . -type f ! -path './DEBIAN/*' -printf '%P\0' | xargs -0 md5sum) > "$CTRL/md5sums"

  if command -v dpkg-deb >/dev/null; then
    mkdir -p "$ROOT/DEBIAN"
    cp "$CTRL/control" "$CTRL/md5sums" "$ROOT/DEBIAN/"
    dpkg-deb --root-owner-group --build "$ROOT" "$DEB" >/dev/null
    rm -rf "$ROOT/DEBIAN"
  else
    # A .deb is an ar archive of: debian-binary, control.tar.gz, data.tar.gz (in that order)
    W="$STAGE/deb"
    mkdir -p "$W"
    echo "2.0" > "$W/debian-binary"
    tar -C "$CTRL" --owner=0 --group=0 --numeric-owner -czf "$W/control.tar.gz" ./control ./md5sums
    tar -C "$ROOT" --owner=0 --group=0 --numeric-owner -czf "$W/data.tar.gz" .
    rm -f "$DEB"
    (cd "$W" && ar rc "$DEB" debian-binary control.tar.gz data.tar.gz)
  fi
  echo "Made $DEB"
fi
