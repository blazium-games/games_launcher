#!/usr/bin/env bash
# An exported launcher must refuse content that is not its own. Usage: check_content_lock.sh <launcher>
set -euo pipefail
exe="$(realpath "$1")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
export HOME="$work/home" APPDATA="$work/home"
mkdir -p "$HOME" .godot

printf 'extends SceneTree\nfunc _init():\n\tprint("FOREIGN CONTENT RAN")\n\tquit()\n' > script.gd
printf 'extends Node\nfunc _ready():\n\tprint("FOREIGN CONTENT RAN")\n\tget_tree().quit()\n' > node.gd
printf '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://node.gd" id="1"]\n[node name="Node" type="Node"]\nscript = ExtResource("1")\n' > scene.tscn
printf 'config_version=5\n[application]\nrun/main_scene="res://scene.tscn"\n' > project.godot
python="$(command -v python3 || command -v python)"
"$python" -m zipfile -c pack.zip project.godot node.gd scene.tscn
rm project.godot

refused() {
  local name="$1" code=0
  shift
  timeout 60 "$exe" --headless "$@" > out.txt 2>&1 || code=$?
  if grep -q "FOREIGN CONTENT RAN" out.txt || [ "$code" -ne 1 ] || ! grep -q "only runs its own content" out.txt; then
    cat out.txt
    echo "::error::the exported launcher did not refuse $name (exit $code)"
    exit 1
  fi
  echo "refused: $name"
}

refused "--script" --script script.gd
refused "--main-pack" --main-pack pack.zip
refused "--scene" --scene scene.tscn
refused "a scene file" scene.tscn
printf '[application]\nrun/main_scene="res://scene.tscn"\n' > override.cfg
refused "override.cfg in the start folder"
rm override.cfg

# The start folder may name an extension. The launcher must not look at it.
echo 'res://foreign.gdextension' > .godot/extension_list.cfg
timeout 60 "$exe" --headless --ensure-launcher-remote > out.txt 2>&1 || { cat out.txt; echo "::error::the launcher did not start next to a foreign extension list"; exit 1; }
if grep -q "foreign.gdextension" out.txt; then
  cat out.txt
  echo "::error::the launcher read the extension list of the start folder"
  exit 1
fi
echo "ignored: extension list in the start folder"
