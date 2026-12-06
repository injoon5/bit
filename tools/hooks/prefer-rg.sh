#!/bin/sh
# PreToolUse hook for Bash: block grep/find searches and point the agent to ripgrep.
cmd=$(/usr/bin/jq -r '.tool_input.command // empty')
[ -z "$cmd" ] && exit 0
if printf '%s' "$cmd" | /usr/bin/grep -Eq '(^|[;&|(`[:space:]])(e|f)?grep([[:space:]]|$)'; then
  echo "Use ripgrep, not grep: rg PATTERN [path], rg -l, rg -c, rg -n -C2, rg -g '*.swift'; filter output with '| rg PATTERN'." >&2
  exit 2
fi
if printf '%s' "$cmd" | /usr/bin/grep -Eq '(^|[;&|(`[:space:]])find[[:space:]]' && printf '%s' "$cmd" | /usr/bin/grep -Eq '[[:space:]]-(i?name|i?path|regex|type)[[:space:]]'; then
  echo "Use ripgrep to list files, not find: rg --files -g 'GLOB' [path] (respects .gitignore; add --hidden or -uu if needed)." >&2
  exit 2
fi
exit 0
