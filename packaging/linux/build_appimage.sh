#!/bin/sh
# Build a portable BlaziumLauncher AppImage from an exported Linux tree.
# The .deb remains the system install. This image runs without root.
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

# Scope manual updates to the portable installation, even when extracted.
touch "$APPDIR/usr/bin/.blazium-appimage"
if [ -e "$OUTPUT" ] || [ -L "$OUTPUT" ]; then
  echo "Choose a new output path: $OUTPUT" >&2
  exit 1
fi
mkdir -p "$(dirname "$OUTPUT")"
if [ "$STAGE_ONLY" -eq 1 ]; then
  cp -a "$APPDIR" "$OUTPUT"
  exit 0
fi

# Pin the runtime too. Without --runtime-file the tool fetches another
# executable at build time. Leave embedded packs and helper binaries intact.
fetch() {
  curl --fail --silent --show-error --location --retry 3 --proto '=https' "$1" -o "$2"
  printf '%s  %s\n' "$3" "$2" | sha256sum --check -
}
fetch https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage \
  "$WORK/appimagetool" e8c1169c4af66c3184d7ee110713d4be04befe671fa358e2c1591ee840553b03
fetch https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64 \
  "$WORK/runtime" 617aa77314d57c8b8e4fae9c3f0b35af7b30d5529cb69e98f64f92510ed98a46
chmod +x "$WORK/appimagetool"
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$WORK/appimagetool" \
  --no-appstream --runtime-file "$WORK/runtime" "$APPDIR" "$WORK/app.AppImage"
chmod +x "$WORK/app.AppImage"

# Inspect the final filesystem, including every helper and version marker.
(cd "$WORK" && ./app.AppImage --appimage-extract >/dev/null)
for file in "$APPDIR"/usr/bin/*; do
  cmp "$file" "$WORK/squashfs-root/usr/bin/$(basename "$file")"
done
test -x "$WORK/squashfs-root/AppRun"
test -f "$WORK/squashfs-root/usr/bin/.blazium-appimage"
mv "$WORK/app.AppImage" "$OUTPUT"
echo "Wrote $OUTPUT"
