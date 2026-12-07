#!/bin/bash
# Repo lints (rg one-liners). Prints each hit; exits 1 if any.
case "${1:-}" in -h|--help) sed -n '2p' "$0" | cut -c3-; exit 0;; esac
cd "$(dirname "$0")/.." || exit 1
fail=0
lint() { # lint NAME PATTERN [rg args…]
  local name=$1 pat=$2; shift 2
  local hits; hits=$(rg -n "$pat" "$@" 2>/dev/null | rg -v 'lint:allow' )
  if [ -n "$hits" ]; then printf '%s\n%s\n' "lint: $name" "$hits" | head -40; fail=1; fi
}
SRC=(Apps Packages Server/src Server/test tools project.yml README.md CLAUDE.md
     -g '!**/Tests/Fixtures/**' -g '!**/Tests/Goldens/**' -g '!*.{otf,ttf,svg}' -g '!*NOTICE*' -g '!*OFL*' -g '!tools/lint.sh'
     -g '!Server/src/notFound.ts' -g '!Server/src/serverPage.ts')  # generated pages (inline SVG): Branding/share, Site/web
# Code is named after features, not after when it was built.
lint "milestone or pass name" '\bM[0-9]+(-[0-9a-z]+)?\b|\bRendA\b|DesignPass|[Dd]esign[- ]pass|\b[Pp]hase ?[0-9]\b|\b[Rr]ound ?[0-9]+\b|\b[Bb]atch[- ][AB]\b|\buntangle\b|\+Asks\b|\+Parity\b' "${SRC[@]}"
lint "link to a deleted doc" 'PLAN\.md|PLAN §|research/' "${SRC[@]}"
lint "old seed flag (use -BitFixture)" 'BitSeed' "${SRC[@]}"
# Personal software: no system integrations, no push (free account).
lint "banned framework" 'import (AppIntents|CoreSpotlight|WidgetKit)\b' Apps Packages
lint "push entitlement" 'aps-environment' Apps project.yml
exit $fail
