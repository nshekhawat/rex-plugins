#!/bin/sh
# Installs Smart Links into your Rex config.
#   ./install.sh             link the plugin and add it to init.lua
#   ./install.sh uninstall   remove both
# Safe to run again. init.lua is backed up before its first change.
set -eu

repo=$(cd "$(dirname "$0")" && pwd)
config_dir=${REX_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/rex}
init=$config_dir/init.lua
link=$config_dir/smart_links
begin='-- >>> smart-links >>>'
end='-- <<< smart-links <<<'

strip_block() {
  [ -f "$init" ] || return 0
  # Removes the block and the blank lines just above it.
  awk -v b="$begin" -v e="$end" '
    $0 == b { skip = 1; held = ""; next }
    skip    { if ($0 == e) skip = 0; next }
    $0 == "" { held = held "\n"; next }
    { printf "%s%s\n", held, $0; held = "" }
  ' "$init" > "$init.tmp" && mv "$init.tmp" "$init"
}

if [ "${1:-install}" = uninstall ]; then
  [ -L "$link" ] && rm "$link"
  strip_block
  echo "Removed Smart Links from $config_dir. Run: rex config reload"
  exit 0
fi

mkdir -p "$config_dir"
if [ -e "$link" ] && [ ! -L "$link" ]; then
  echo "error: $link exists and is not a link made by this script; move it away first" >&2
  exit 1
fi
ln -sfn "$repo/lua/smart_links" "$link"

touch "$init"
if ! grep -qF -e "$begin" "$init"; then
  [ -e "$init.before-smart-links" ] || cp "$init" "$init.before-smart-links"
  cat >> "$init" <<BLOCK

$begin
-- Installed from $repo. Options are described in its README.
require("smart_links").setup{
  editor = "${SMART_LINKS_EDITOR:-vscode}",
  key = "${SMART_LINKS_KEY:-cmd+shift+o}",
}
$end
BLOCK
  echo "Added Smart Links to $init (backup: $init.before-smart-links)"
else
  echo "Smart Links is already in $init; left it as it is"
fi

if command -v rex >/dev/null 2>&1; then
  rex config reload && echo "Reloaded the Rex config."
else
  echo "Run: rex config reload"
fi
