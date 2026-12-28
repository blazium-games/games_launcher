#!/bin/sh
# Build a portable BlaziumLauncher AppImage from an exported Linux tree.
# The .deb remains the system install. This image runs without root and bundles
# the libraries the launcher, crash reporter, blazium-cli and chauffeur need.
#
#   packaging/linux/build_appimage.sh --source export --version 1.2.3 --output dist/BlaziumLauncher-1.2.3-x86_64.AppImage
#   packaging/linux/build_appimage.sh --source export --version 1.2.3 --output /tmp/out.AppImage --stage-only
set -eu

SOURCE=""
VERSION=""
OUTPUT=""
STAGE_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --source) SOURCE="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --output) OUTPUT="$2"; shift 2 ;;
    --stage-only) STAGE_ONLY=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$SOURCE" ] || [ -z "$VERSION" ] || [ -z "$OUTPUT" ]; then
  echo "usage: build_appimage.sh --source DIR --version VER --output FILE [--stage-only]" >&2
  exit 2
fi

ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
PACKAGING="${ROOT}/packaging/linux"
SOURCE="$(CDPATH= cd -- "$SOURCE" && pwd)"

need() {
  if [ ! -f "$1" ]; then
    echo "AppImage source is missing $1" >&2
    exit 1
  fi
}

need "${SOURCE}/BlaziumLauncher"
need "${SOURCE}/crash_reporter"
need "${SOURCE}/blazium-cli"
need "${SOURCE}/chauffeur"
need "${SOURCE}/VERSION"
need "${PACKAGING}/appimage/blazium-games.desktop"
need "${PACKAGING}/appimage/blazium-games.png"
need "${PACKAGING}/appimage/AppRun"
need "${ROOT}/LICENSE"
need "${ROOT}/packaging/notices/NOTICE.txt"
need "${ROOT}/packaging/notices/ENGINE_LICENSE.txt"
need "${ROOT}/packaging/notices/ENGINE_COPYRIGHT.txt"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
APPDIR="${WORK}/AppDir"
mkdir -p "${APPDIR}/usr/bin" "${APPDIR}/usr/share/applications" "${APPDIR}/usr/share/doc/blazium-games" "${APPDIR}/usr/share/icons/hicolor/256x256/apps"

install -m 0755 "${SOURCE}/BlaziumLauncher" "${APPDIR}/usr/bin/BlaziumLauncher"
install -m 0755 "${SOURCE}/crash_reporter" "${APPDIR}/usr/bin/crash_reporter"
install -m 0755 "${SOURCE}/blazium-cli" "${APPDIR}/usr/bin/blazium-cli"
install -m 0755 "${SOURCE}/chauffeur" "${APPDIR}/usr/bin/chauffeur"
install -m 0644 "${SOURCE}/VERSION" "${APPDIR}/usr/bin/VERSION"
install -m 0755 "${PACKAGING}/appimage/AppRun" "${APPDIR}/AppRun"
install -m 0644 "${PACKAGING}/appimage/blazium-games.desktop" "${APPDIR}/blazium-games.desktop"
install -m 0644 "${PACKAGING}/appimage/blazium-games.desktop" "${APPDIR}/usr/share/applications/blazium-games.desktop"
install -m 0644 "${PACKAGING}/appimage/blazium-games.png" "${APPDIR}/blazium-games.png"
install -m 0644 "${PACKAGING}/appimage/blazium-games.png" "${APPDIR}/usr/share/icons/hicolor/256x256/apps/blazium-games.png"
install -m 0644 "${ROOT}/LICENSE" "${APPDIR}/usr/share/doc/blazium-games/LAUNCHER_LICENSE.txt"
install -m 0644 "${ROOT}/packaging/notices/NOTICE.txt" "${APPDIR}/usr/share/doc/blazium-games/NOTICE.txt"
install -m 0644 "${ROOT}/packaging/notices/ENGINE_LICENSE.txt" "${APPDIR}/usr/share/doc/blazium-games/ENGINE_LICENSE.txt"
install -m 0644 "${ROOT}/packaging/notices/ENGINE_COPYRIGHT.txt" "${APPDIR}/usr/share/doc/blazium-games/ENGINE_COPYRIGHT.txt"

# The menu name and the icon name have to match, and the launch command stays
# inside the image. A path under /opt belongs to the .deb, not this package.
desktop="${APPDIR}/blazium-games.desktop"
grep -q '^Exec=BlaziumLauncher %u$' "$desktop"
grep -q '^Icon=blazium-games$' "$desktop"
grep -q 'x-scheme-handler/blazium' "$desktop"
if grep -q '/opt/blazium' "$desktop"; then
  echo "AppImage desktop file points at the system install" >&2
  exit 1
fi
if ! grep -Fxq "$VERSION" "${APPDIR}/usr/bin/VERSION"; then
  echo "VERSION file is not ${VERSION}" >&2
  exit 1
fi

if [ "$STAGE_ONLY" -eq 1 ]; then
  rm -rf "$OUTPUT"
  mkdir -p "$(dirname "$OUTPUT")"
  cp -a "$APPDIR" "$OUTPUT"
  echo "Staged AppDir at $OUTPUT"
  exit 0
fi

if ! command -v patchelf >/dev/null 2>&1; then
  echo "patchelf is required to bundle libraries into the AppImage" >&2
  exit 1
fi

# Pinned bytes. Replace the hash only after reviewing a new upstream file.
# linuxdeploy 1-alpha-20251107-1 and the appimagetool continuous build fetched with these hashes.
LINUXDEPLOY_URL="https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-x86_64.AppImage"
LINUXDEPLOY_SHA256="c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
APPIMAGETOOL_SHA256="e8c1169c4af66c3184d7ee110713d4be04befe671fa358e2c1591ee840553b03"

fetch_tool() {
  url="$1"
  dest="$2"
  want="$3"
  if [ -f "$dest" ]; then
    got="$(sha256sum "$dest" | awk '{print $1}')"
    if [ "$got" = "$want" ]; then
      chmod +x "$dest"
      return
    fi
    rm -f "$dest"
  fi
  curl -fsSL -o "${dest}.partial" -L "$url"
  got="$(sha256sum "${dest}.partial" | awk '{print $1}')"
  if [ "$got" != "$want" ]; then
    echo "Refusing ${url}: SHA-256 is ${got}, expected ${want}" >&2
    rm -f "${dest}.partial"
    exit 1
  fi
  mv "${dest}.partial" "$dest"
  chmod +x "$dest"
}

cache="${XDG_CACHE_HOME:-${HOME}/.cache}/blazium-appimage"
mkdir -p "$cache"
fetch_tool "$LINUXDEPLOY_URL" "${cache}/linuxdeploy-x86_64.AppImage" "$LINUXDEPLOY_SHA256"
fetch_tool "$APPIMAGETOOL_URL" "${cache}/appimagetool-x86_64.AppImage" "$APPIMAGETOOL_SHA256"

export APPIMAGE_EXTRACT_AND_RUN=1
export ARCH=x86_64
"${cache}/linuxdeploy-x86_64.AppImage" --appdir "$APPDIR" \
  --executable "${APPDIR}/usr/bin/BlaziumLauncher" \
  --executable "${APPDIR}/usr/bin/crash_reporter" \
  --executable "${APPDIR}/usr/bin/blazium-cli" \
  --executable "${APPDIR}/usr/bin/chauffeur" \
  --desktop-file "${APPDIR}/blazium-games.desktop" \
  --icon-file "${APPDIR}/blazium-games.png"

mkdir -p "$(dirname "$OUTPUT")"
"${cache}/appimagetool-x86_64.AppImage" --no-appstream "$APPDIR" "$OUTPUT"
test -s "$OUTPUT"
echo "Wrote $OUTPUT"
