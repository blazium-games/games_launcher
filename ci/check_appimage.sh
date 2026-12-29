#!/usr/bin/env bash
# Exercise the same packager on pull requests without signing credentials
# or a private editor. Never install the reference package on the runner.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
version=0.2.73
curl -fsSL --retry 3 --proto '=https' \
  "https://github.com/blazium-games/games_launcher/releases/download/launcher-v0.2.73/blazium-games_0.2.73_amd64.deb" -o "$work/ref.deb"
echo "48e9a7ecfe71b3f64a0b98673a958175c00684855051b5064ea94d3d070cf190  $work/ref.deb" | sha256sum --check -
dpkg-deb -x "$work/ref.deb" "$work/ref"
tree="$work/ref/opt/blazium"
src="$work/test files"
mkdir -p "$src"
cp -a "$tree/games/." "$src/"
cp "$tree/bin/chauffeur" "$src/"
image="$work/BlaziumLauncher-x86_64.AppImage"
packaging/linux/build_appimage.sh --source "$src" --version "$version" --output "$image"
ci/smoke_appimage.sh "$image"
