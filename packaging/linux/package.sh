#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-}"
BUNDLE_DIR="${2:-build/linux/x64/release/bundle}"
OUT_DIR="${3:-dist}"

if [ -z "$VERSION" ]; then
  echo "Usage: $0 <version> [bundle-dir] [out-dir]" >&2
  exit 2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
if [ ! -d "$BUNDLE_DIR" ]; then
  echo "Missing bundle directory: $BUNDLE_DIR" >&2
  exit 1
fi
BUNDLE_DIR="$(cd "$BUNDLE_DIR" && pwd)"

for required in \
  "$BUNDLE_DIR/obtainium_nexus" \
  "$BUNDLE_DIR/lib/libflutter_linux_gtk.so" \
  "$BUNDLE_DIR/data/icudtl.dat"; do
  if [ ! -e "$required" ]; then
    echo "Missing bundle file: $required" >&2
    exit 1
  fi
done

PACKAGE_NAME="obtainium-nexus"
MAINTAINER="shido275"
HOMEPAGE="https://shido275.github.io/Obtainium-Nexus/"
DESKTOP_ID="io.github.shido275.obtainiumnexus"
DESKTOP_FILE="$REPO_ROOT/linux/data/$DESKTOP_ID.desktop"
ICON_FILE="$REPO_ROOT/linux/data/$DESKTOP_ID.png"
LICENSE_FILE="$REPO_ROOT/LICENSE.txt"
APPIMAGE_TOOL_URL="${APPIMAGE_TOOL_URL:-https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage}"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# Portable tar.gz directory (same layout as desktop-checks)
TAR_STAGE="$WORK_DIR/tar/$PACKAGE_NAME-linux-x64"
mkdir -p "$TAR_STAGE/share/applications" "$TAR_STAGE/share/icons/hicolor/256x256/apps"
cp -a "$BUNDLE_DIR/." "$TAR_STAGE/"
install -m 644 "$DESKTOP_FILE" "$TAR_STAGE/share/applications/$DESKTOP_ID.desktop"
install -m 644 "$ICON_FILE" "$TAR_STAGE/share/icons/hicolor/256x256/apps/$DESKTOP_ID.png"
tar -czf "$OUT_DIR/$PACKAGE_NAME-linux-x64.tar.gz" -C "$WORK_DIR/tar" "$PACKAGE_NAME-linux-x64"

# Shared install root for deb, rpm and Arch packages
ROOT="$WORK_DIR/root"
mkdir -p \
  "$ROOT/opt/$PACKAGE_NAME" \
  "$ROOT/usr/bin" \
  "$ROOT/usr/share/applications" \
  "$ROOT/usr/share/icons/hicolor/256x256/apps" \
  "$ROOT/usr/share/licenses/$PACKAGE_NAME"
cp -a "$BUNDLE_DIR/." "$ROOT/opt/$PACKAGE_NAME/"
ln -s "/opt/$PACKAGE_NAME/obtainium_nexus" "$ROOT/usr/bin/obtainium_nexus"
install -m 644 "$DESKTOP_FILE" "$ROOT/usr/share/applications/$DESKTOP_ID.desktop"
install -m 644 "$ICON_FILE" "$ROOT/usr/share/icons/hicolor/256x256/apps/$DESKTOP_ID.png"
install -m 644 "$LICENSE_FILE" "$ROOT/usr/share/licenses/$PACKAGE_NAME/LICENSE.txt"

# Debian package
DEB_ROOT="$WORK_DIR/deb"
cp -a "$ROOT" "$DEB_ROOT"
mkdir -p "$DEB_ROOT/DEBIAN" "$DEB_ROOT/usr/share/doc/$PACKAGE_NAME"
install -m 644 "$LICENSE_FILE" "$DEB_ROOT/usr/share/doc/$PACKAGE_NAME/copyright"
INSTALLED_SIZE="$(du -sk "$ROOT" | cut -f1)"
cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: $PACKAGE_NAME
Version: $VERSION
Section: utils
Priority: optional
Architecture: amd64
Maintainer: $MAINTAINER
Installed-Size: $INSTALLED_SIZE
Depends: libgtk-3-0 | libgtk-3-0t64, libblkid1, liblzma5, libstdc++6, libc6
Homepage: $HOMEPAGE
Description: Apps from the source, on every screen.
 Obtainium Nexus is a cross-platform fork of Obtainium. It installs and
 updates Android apps directly from their release sources.
EOF
dpkg-deb --root-owner-group --build "$DEB_ROOT" "$OUT_DIR/${PACKAGE_NAME}_${VERSION}_amd64.deb" >/dev/null

# RPM package
RPM_TOP="$WORK_DIR/rpmbuild"
mkdir -p "$RPM_TOP"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}
cat > "$RPM_TOP/SPECS/$PACKAGE_NAME.spec" <<EOF
Name: $PACKAGE_NAME
Version: $VERSION
Release: 1
Summary: Apps from the source, on every screen.
License: GPL-3.0-only
URL: $HOMEPAGE
BuildArch: x86_64
AutoReqProv: no
Requires: gtk3, glibc
Requires: (libstdc++ or libstdc++6)
Requires: (libblkid or libblkid1)
Requires: (xz-libs or liblzma5)

%description
Obtainium Nexus is a cross-platform fork of Obtainium. It installs and
updates Android apps directly from their release sources.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}
cp -a "$ROOT/." %{buildroot}/

%files
/opt/$PACKAGE_NAME
/usr/bin/obtainium_nexus
/usr/share/applications/$DESKTOP_ID.desktop
/usr/share/icons/hicolor/256x256/apps/$DESKTOP_ID.png
/usr/share/licenses/$PACKAGE_NAME/LICENSE.txt

%changelog
EOF
rpmbuild --define "_topdir $RPM_TOP" --define "_build_id_links none" -bb "$RPM_TOP/SPECS/$PACKAGE_NAME.spec" >/dev/null
cp "$RPM_TOP/RPMS/x86_64/${PACKAGE_NAME}-${VERSION}-1.x86_64.rpm" "$OUT_DIR/"

# Arch Linux package
ARCH_ROOT="$WORK_DIR/arch"
cp -a "$ROOT" "$ARCH_ROOT"
ARCH_SIZE="$(du -sb "$ARCH_ROOT" | cut -f1)"
BUILD_DATE="$(date +%s)"
cat > "$ARCH_ROOT/.PKGINFO" <<EOF
pkgname = $PACKAGE_NAME
pkgbase = $PACKAGE_NAME
pkgver = ${VERSION}-1
pkgdesc = Apps from the source, on every screen.
url = $HOMEPAGE
builddate = $BUILD_DATE
packager = $MAINTAINER
size = $ARCH_SIZE
arch = x86_64
license = GPL-3.0-only
depend = gtk3
depend = gcc-libs
depend = glibc
depend = util-linux-libs
depend = xz
EOF
(
  cd "$ARCH_ROOT"
  LANG=C bsdtar -cf - --format=mtree \
    --options='!all,use-set,type,uid,gid,mode,time,size,md5,sha256,link' \
    .PKGINFO opt usr |
    sed -E 's/uid=[0-9]+/uid=0/g; s/gid=[0-9]+/gid=0/g' |
    gzip -n > .MTREE
  tar --owner=0 --group=0 --numeric-owner --zstd -cf \
    "$OUT_DIR/${PACKAGE_NAME}-${VERSION}-1-x86_64.pkg.tar.zst" \
    .PKGINFO .MTREE opt usr
)

# AppImage
APPIMAGE_DIR="$WORK_DIR/AppDir"
mkdir -p "$APPIMAGE_DIR"
cp -a "$BUNDLE_DIR/." "$APPIMAGE_DIR/"
cat > "$APPIMAGE_DIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
export LD_LIBRARY_PATH="$HERE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$HERE/obtainium_nexus" "$@"
EOF
chmod +x "$APPIMAGE_DIR/AppRun"
sed "s|^Exec=.*|Exec=AppRun %U|" "$DESKTOP_FILE" > "$APPIMAGE_DIR/$DESKTOP_ID.desktop"
install -m 644 "$ICON_FILE" "$APPIMAGE_DIR/$DESKTOP_ID.png"

APPIMAGE_TOOL="$WORK_DIR/appimagetool"
curl -fsSL --retry 3 --retry-delay 2 -o "$APPIMAGE_TOOL" "$APPIMAGE_TOOL_URL"
chmod +x "$APPIMAGE_TOOL"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGE_TOOL" \
  "$APPIMAGE_DIR" "$OUT_DIR/${PACKAGE_NAME}-${VERSION}-x86_64.AppImage"

ls -lh \
  "$OUT_DIR/$PACKAGE_NAME-linux-x64.tar.gz" \
  "$OUT_DIR/${PACKAGE_NAME}_${VERSION}_amd64.deb" \
  "$OUT_DIR/${PACKAGE_NAME}-${VERSION}-1.x86_64.rpm" \
  "$OUT_DIR/${PACKAGE_NAME}-${VERSION}-1-x86_64.pkg.tar.zst" \
  "$OUT_DIR/${PACKAGE_NAME}-${VERSION}-x86_64.AppImage"
