#!/bin/sh
# Runs one Explain request in its floating pane:
#   run.sh PROMPT_FILE HEADER -- COMMAND...
# The prompt goes to COMMAND's stdin, unless an argument is exactly {prompt},
# which is then replaced by it. The prompt file is deleted once read.
file=$1 header=$2
shift 3

# The agent is asked a question, not given the session: without these it
# would see Rex's hooks and could drive the panes.
unset REX_BLOCK REX_SESSION REX_SERVER REX_CLIENT

prompt=$(cat "$file") || exit 1
rm -f "$file"

printf '\033[1m%s\033[0m\n\033[2m%s\033[0m\n\n' "$header" "$*"

placeholder=
for arg; do [ "$arg" = "{prompt}" ] && placeholder=1; done

if [ -n "$placeholder" ]; then
  for arg; do
    shift
    if [ "$arg" = "{prompt}" ]; then set -- "$@" "$prompt"; else set -- "$@" "$arg"; fi
  done
  "$@" </dev/null
else
  printf '%s\n' "$prompt" | "$@"
fi
status=$?

if [ "$status" -eq 0 ]; then
  printf '\n\033[2m— done. Close this pane when you have read it.\033[0m\n'
elif [ "$status" -eq 127 ]; then
  printf '\n\033[31m— "%s" was not found. Check agents in the explain setup in init.lua.\033[0m\n' "$1"
else
  printf '\n\033[31m— the agent exited with status %s.\033[0m\n' "$status"
fi
