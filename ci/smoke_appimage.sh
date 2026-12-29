#!/usr/bin/env bash
set -euo pipefail
profile=$(mktemp -d)
trap 'rm -rf "$profile"' EXIT
export HOME="$profile" XDG_DATA_HOME="$profile/data" XDG_CONFIG_HOME="$profile/config" XDG_CACHE_HOME="$profile/cache"
timeout 60 "$1" --appimage-extract-and-run --headless --quit 2>&1 | tee "$profile/start.log"
if grep -Ei 'SCRIPT ERROR|Failed to load project|[Cc]ouldn.t load project|Can.t open project' "$profile/start.log"; then
  exit 1
fi
