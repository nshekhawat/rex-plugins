#!/bin/sh
# Installs plugins from this repo into your Rex config.
#   ./install.sh                       install every plugin
#   ./install.sh smart_links           install only the ones named
#   ./install.sh uninstall [names...]  remove them (all when none are named)
# Safe to run again: a plugin already in init.lua is left as it is.
# init.lua is backed up before this script first changes it.
set -eu

repo=$(cd "$(dirname "$0")" && pwd)
config_dir=${REX_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/rex}
init=$config_dir/init.lua
all="smart_links explain"

action=install
if [ "${1:-}" = uninstall ] || [ "${1:-}" = install ]; then action=$1; shift; fi
plugins=${*:-$all}
for p in $plugins; do
  case " $all " in *" $p "*) ;; *) echo "error: no plugin called $p. Plugins are: $all" >&2; exit 1 ;; esac
done

# The markers around each plugin's block in init.lua.
marker() { printf '%s' "$1" | tr _ -; }
begin() { echo "-- >>> $(marker "$1") >>>"; }
end() { echo "-- <<< $(marker "$1") <<<"; }

strip_block() {
  [ -f "$init" ] || return 0
  # Removes the block and the blank lines just above it.
  awk -v b="$(begin "$1")" -v e="$(end "$1")" '
    $0 == b { skip = 1; held = ""; next }
    skip    { if ($0 == e) skip = 0; next }
    $0 == "" { held = held "\n"; next }
    { printf "%s%s\n", held, $0; held = "" }
  ' "$init" > "$init.tmp" && mv "$init.tmp" "$init"
}

smart_links_block() {
  cat <<LUA
require("smart_links").setup{
  editor = "${SMART_LINKS_EDITOR:-auto}",
  key = "${SMART_LINKS_KEY:-cmd+shift+o}",
}
LUA
}

# Explain asks whatever agent you give it. To start you off, this lists the
# agent tools found on this machine; edit the list to taste.
explain_block() {
  agent_line() {
    printf '    %-9s = { %s },\n' "$1" "$2"
  }
  agents=$(
    command -v claude   >/dev/null 2>&1 && agent_line claude '"claude", "-p", "--no-session-persistence", "--tools", ""'
    command -v pi       >/dev/null 2>&1 && agent_line pi '"pi", "-p"'
    command -v opencode >/dev/null 2>&1 && agent_line opencode '"opencode", "run", "{prompt}"'
    command -v llm      >/dev/null 2>&1 && agent_line llm '"llm"'
    if command -v ollama >/dev/null 2>&1; then
      model=$(ollama list 2>/dev/null | awk 'NR > 1 && $3 != "-" { print $1; exit }')
      [ -n "$model" ] && agent_line ollama "\"ollama\", \"run\", \"$model\""
    fi
    true
  )
  first=$(printf '%s\n' "$agents" | awk 'NF { print $1; exit }')
  default=${EXPLAIN_AGENT:-$first}
  echo 'require("explain").setup{'
  echo '  -- Any command that reads a prompt on stdin, or takes it as a "{prompt}" argument.'
  echo '  agents = {'
  if [ -n "$agents" ]; then
    printf '%s\n' "$agents"
  else
    echo '    -- claude = { "claude", "-p" },'
    echo '    -- ollama = { "ollama", "run", "llama3.2" },'
  fi
  echo '  },'
  [ -n "$default" ] && echo "  agent = \"$default\","
  echo '  keys = {'
  echo "    explain = \"${EXPLAIN_KEY:-cmd+shift+e}\","
  echo "    ask = \"${EXPLAIN_ASK_KEY:-cmd+shift+k}\","
  echo '  },'
  echo '}'
}

for p in $plugins; do
  link=$config_dir/$p
  if [ "$action" = uninstall ]; then
    [ -L "$link" ] && rm "$link"
    strip_block "$p"
    echo "Removed $p from $config_dir"
    continue
  fi

  mkdir -p "$config_dir"
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    echo "error: $link exists and is not a link made by this script; move it away first" >&2
    exit 1
  fi
  ln -sfn "$repo/lua/$p" "$link"

  touch "$init"
  if grep -qF -e "$(begin "$p")" "$init"; then
    echo "$p is already in $init; left it as it is"
    continue
  fi
  [ -e "$init.before-rex-plugins" ] || cp "$init" "$init.before-rex-plugins"
  {
    echo
    begin "$p"
    echo "-- Installed from $repo. Options: $repo/docs/$(marker "$p").md"
    "${p}_block"
    end "$p"
  } >> "$init"
  echo "Added $p to $init (backup: $init.before-rex-plugins)"
done

if command -v rex >/dev/null 2>&1; then
  rex config reload >/dev/null && echo "Reloaded the Rex config."
else
  echo "Run: rex config reload"
fi
