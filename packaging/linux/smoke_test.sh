#!/bin/sh
# Installs the .deb given as $1 in a clean system, checks what it promises, upgrades it, and removes it.
# Run it as root inside a throwaway container: it writes to /opt, /usr and /etc.
set -eu
deb="$1"
fail() { echo "FAIL: $*" >&2; exit 1; }

dpkg -i "$deb" >/dev/null 2>&1 || { apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq "$deb" >/dev/null 2>&1; } || fail "install"

for f in /opt/blazium/games/BlaziumLauncher /opt/blazium/games/crash_reporter /opt/blazium/games/blazium-cli \
         /opt/blazium/bin/chauffeur /opt/blazium/bin/blazium-cli /usr/bin/chauffeur; do
  [ -x "$f" ] || fail "missing or not executable: $f"
done
[ -f /opt/blazium/games/VERSION ] || fail "missing VERSION"
[ -f /usr/share/applications/blazium-games.desktop ] || fail "missing launcher .desktop"
grep -q 'x-scheme-handler/blazium' /usr/share/applications/blazium-games-uri.desktop || fail "uri handler not declared"
grep -q 'BLAZIUM=/opt/blazium' /etc/profile.d/blazium.sh || fail "profile.d script missing the BLAZIUM variable"
grep -q 'PATH' /etc/profile.d/blazium.sh || fail "profile.d script does not touch PATH"
path_after=$(sh -c '. /etc/profile.d/blazium.sh; echo "$PATH"')
case ":$path_after:" in *":/opt/blazium/bin:"*) ;; *) fail "PATH lacks /opt/blazium/bin after sourcing profile.d" ;; esac

# Upgrade over itself keeps everything in place.
dpkg -i "$deb" >/dev/null 2>&1 || fail "reinstall"
[ -x /opt/blazium/games/BlaziumLauncher ] || fail "launcher lost after upgrade"
[ -x /opt/blazium/bin/blazium-cli ] || fail "cli lost after upgrade"

# An upgrade replaces an older shared blazium-cli, also while it runs, but not the one that BlaziumHub owns.
shared=/opt/blazium/bin/blazium-cli
cp "$(command -v sleep)" "$shared"
"$shared" 60 &
running=$!
sleep 1
dpkg -i "$deb" >/dev/null 2>&1 || fail "upgrade while the old cli runs"
kill "$running" 2>/dev/null || true
cmp -s /opt/blazium/games/blazium-cli "$shared" || fail "old shared cli kept after upgrade"
[ ! -e /opt/blazium/bin/.blazium-cli.new ] || fail "temporary cli left behind"
mkdir -p /opt/blazium/engine
printf '#!/bin/sh\n' > /opt/blazium/engine/blazium-hub
chmod 755 /opt/blazium/engine/blazium-hub
echo hub > "$shared"
chmod 755 "$shared"
dpkg -i "$deb" >/dev/null 2>&1 || fail "upgrade next to BlaziumHub"
[ "$(cat "$shared")" = hub ] || fail "replaced the cli of BlaziumHub"
rm -rf /opt/blazium/engine

dpkg -r blazium-games >/dev/null 2>&1 || fail "remove"
[ ! -e /opt/blazium/games ] || fail "launcher folder left behind"
[ ! -e /opt/blazium/bin/chauffeur ] || fail "chauffeur left behind"
[ ! -e /usr/bin/chauffeur ] || fail "chauffeur wrapper left behind"
echo "deb smoke test ok"
