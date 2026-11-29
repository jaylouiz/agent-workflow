#!/usr/bin/env bash
# Tests for ledger.sh -f placement (offline, scratch repo). Run: bash skills/aw-retro/test-ledger.sh
set -u
L=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ledger.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
git -C "$T" init -q; cd "$T" || exit 1
fail=0
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want '$3', got '$2'"; fail=1; fi; }
lines() { grep -c '^- \[' "$1" 2>/dev/null || echo 0; }

A="$T/a.md"; B="$T/b.md"
bash "$L" -f "$A" add rediscovery 3 x "lead"; ok "-f before command" "$(lines "$A")" 1
bash "$L" add -f "$A" rediscovery 3 x "after command"; ok "-f after command" "$(lines "$A")" 2
bash "$L" add rediscovery 3 x "trailing" -f "$A"; ok "trailing -f exit 0" "$?" 0
ok "trailing -f writes to the named file" "$(lines "$A")" 3
bash "$L" add rediscovery 3 x "no f at all" -f 2>/dev/null; ok "dangling -f refused" "$?" 64
bash "$L" -f 2>/dev/null; ok "missing -f path refused with 64" "$?" 64
bash "$L" -f "$B" check -- true; ok "-f check" "$(lines "$B")" 1

bash "$L" due >/dev/null 2>&1; ok "plain due still works" "$([ $? -le 1 ] && echo y)" y
# due/close take PATHs: -f is refused in any position (never widens to every ledger)
D="$(bash "$L" dir)"
printf -- '- [wrong-instruction] 9m -> t: other (00:00)\n' >"$D/other.md"
for c in due close; do
  bash "$L" -f "$B" $c >/dev/null 2>&1; ok "leading -f $c refused" "$?" 64
  bash "$L" $c -f "$B" >/dev/null 2>&1; ok "$c -f <file> refused" "$?" 64
done
[ -f "$B" ] && [ -f "$D/other.md" ]; ok "refused close moved nothing" "$?" 0

exit $fail
