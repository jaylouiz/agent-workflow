#!/usr/bin/env bash
# Tests that the scripts find their siblings when called through the skill link (#131): the skills are linked as
# ~/.claude/skills/<skill> -> <checkout>/skills/<skill> and the skill text says to call `<skill dir>/plan.sh`, i.e. the
# link path. Beside the link root lives a `bin/` of its own (~/.claude/bin is common): a script that resolves its
# directory logically then builds `$DIR/../../bin` into that folder instead of the checkout's. `gh` is a stub.
# Run: bash .claude/test-symlink-paths.sh
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$DIR/.." && pwd -P)
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT
export WF_GLOBAL_SETTINGS="$T/no-global-settings.sh" WF_PROTO_DIR="$T/proto-serve" WF_ISSUE_LOG_DIR="$T/logs"
unset WF_REPO GH_REPO
fail=0; n=0
eq() { n=$((n + 1)); [ "$2" = "$3" ] || { fail=$((fail + 1)); echo "FAIL [$1] want '$3' got '$2'"; }; }
check() { n=$((n + 1)); if eval "$2"; then :; else fail=$((fail + 1)); echo "FAIL [$1]"; fi; }

# the link root: its own bin/ (empty: the scripts must not be found there), the skills linked into the checkout
L=$T/claude; mkdir -p "$L/bin" "$L/skills"
for s in "$ROOT"/skills/*/; do ln -s "${s%/}" "$L/skills/$(basename "$s")"; done
C=$L/skills/aw-coordinate # the path the skill text names

mkdir -p "$T/bin" "$T/fix" "$T/repo/.claude" "$T/ledger" "$T/logs/acme/widgets"
cat >"$T/bin/gh" <<'EOS'
#!/usr/bin/env bash
case "$1 $2" in
  "issue view") case "$*" in *--json*state*) echo '{"state":"OPEN","labels":[{"name":"ready"}]}' ;; *) echo "Fix the thing" ;; esac ;;
  "pr list") cat "$FIX/prs.json" ;;
  "pr view") jq -n --arg h "abc1234" --slurpfile p "$FIX/prs.json" '{headRefOid: $h, body: $p[0][0].body}' ;;
  *) exit 1 ;;
esac
EOS
chmod +x "$T/bin/gh"; export PATH="$T/bin:$PATH" FIX="$T/fix"
cd "$T/repo" || exit 1
git init -q; git remote add origin https://github.com/acme/widgets.git
echo 'WF_PORTS=39101-39103' >.claude/issue-workflow.sh
jq -n --arg body "$(printf 'Closes #21\n\n## Review\nroute: reviewer · by: opus\n- [medium] y (a.sh:3) -> fixed abc\nlows: 0\n')" \
  '[{number: 210, headRefName: "fix/21-j", body: $body}]' >"$FIX/prs.json"
printf -- '- 2026-11-28T00:00Z round: fix 1 settled abc1234\n' >"$T/logs/acme/widgets/21.md"

# plan.sh reads the round state through rounds.sh (which runs decide.sh): "unknown round state unreadable" when the bin/ is the link root's
want=$(bash "$ROOT/skills/aw-coordinate/plan.sh" 21 2>&1 | cut -f2,3)
eq "plan.sh by the checkout path: the round is read" "$want" "delta-review	lane=ready pr=210 branch=fix/21-j round=1"
eq "plan.sh through the link gives the same line" "$(bash "$C/plan.sh" 21 2>&1 | cut -f2,3)" "$want"

# proto-serve.sh as spec.sh and next.sh call it, through $DIR/../../bin of the link path
eq "proto-serve.sh port through the link" "$(bash "$C/../../bin/proto-serve.sh" port 7 2>&1)" "3111"

# spec.sh design: names the preview port it reserved through proto-serve.sh
out=$(bash "$C/spec.sh" design 8 --ledger "$T/ledger" 2>&1)
check "spec.sh design through the link names a preview port" 'printf "%s" "$out" | grep -Eq "preview port 31(1[1-9])"'
check "spec.sh design through the link: no 'no free preview port'" '! printf "%s" "$out" | grep -q "no free preview port"'

# next.sh and the setup scripts source lib.sh through the same pattern
check "next.sh through the link finds lib.sh" '! bash "$C/next.sh" 2>&1 | grep -q "No such file"'
check "labels.sh through the link finds lib.sh" '! bash "$L/skills/aw-setup/labels.sh" --help 2>&1 | grep -q "No such file"'

# no script of bin/ or skills/ may resolve its own directory logically again
bad=$(cd "$ROOT" && grep -rn --include='*.sh' '^DIR=.*dirname "\${BASH_SOURCE\[0\]}"' bin skills | grep -v '/test-' | grep -v 'cd -P .*pwd -P' | cut -d: -f1,2)
eq "every script resolves its directory physically (cd -P, pwd -P)" "$bad" ""

echo "symlink paths: $((n - fail))/$n passed"; [ "$fail" = 0 ]
