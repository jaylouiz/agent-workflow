#!/usr/bin/env bash
# Integration tests for merge-pr.sh prep/after and config loading, against a local bare origin (gh stubbed).
# Run: bash bin/test-merge-pr-git.sh
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export WF_GLOBAL_SETTINGS="$T/no-global-settings.sh" # never the real ~/.claude settings
export WF_PROTO_DIR="$T/proto-serve" # never the real prototype-server registry
export WF_ISSUE_LOG_DIR="$T/issue-logs" # never the real coordination logs
fail=0; n=0
eq() { n=$((n + 1)); [ "$2" = "$3" ] || { fail=$((fail + 1)); echo "FAIL [$1] want '$3' got '$2'"; }; }
first() { awk '{print $1; exit}'; }
q() { git -c user.email=t@t -c user.name=t "$@"; }

# C1: unquoted ** globs in the config must stay patterns, even where matching files exist.
mkdir -p "$T/g/.claude" "$T/g/store" "$T/g/server/api"; git -C "$T/g" init -q
touch "$T/g/store/tasks.ts" "$T/g/server/api/a.ts"
echo 'WF_RISK_GLOBS=(store/** server/**)' >"$T/g/.claude/issue-workflow.sh"
eq "unquoted glob, new file" "$(cd "$T/g" && printf 'store/new.ts\n' >f && bash "$DIR/merge-pr.sh" route --files f | first)" "reviewer:"
eq "unquoted glob, nested path" "$(cd "$T/g" && printf 'server/api/x/y.ts\n' >f && bash "$DIR/merge-pr.sh" route --files f | first)" "reviewer:"

# I5/M3: every closing reference, line-anchored.
printf 'This fixes #488 regression.\nCloses #10\nCloses #11\nFixes acme/widgets#12\n' >"$T/bi"
eq "issues-of all closing refs" "$(bash "$DIR/merge-pr.sh" issues-of "$T/bi" | tr '\n' ' ')" "10 11 12 "

# Repo: bare origin, main checkout, PR worktree feat/7-x; main moves on after the branch.
R="$T/int"; mkdir -p "$R"; git init -q --bare "$R/origin.git"
git clone -q "$R/origin.git" "$R/main" 2>/dev/null
cd "$R/main" || exit 1
q checkout -q -b main
mkdir .claude
cat >.claude/issue-workflow.sh <<'EOF'
wf_verify() { [ ! -f FAILVERIFY ] || { echo verify-failed; return 1; }; [ ! -f "$T/mkcov" ] || : >cov.out; [ ! -f "$T/rewrite" ] || echo x >>a; echo verify-ok; }
wf_after_merge() { echo "after-merge in $(basename "$PWD") on $(git branch --show-current) keep=$WF_KEEP_CWD"; [ -z "${WF_TEST_RM:-}" ] || rm -rf "$WF_TEST_RM"; }
EOF
echo a >a; q add -A; q commit -qm init; q push -q origin main 2>/dev/null
q worktree add -q -b feat/7-x "$R/wt" 2>/dev/null
(cd "$R/wt" && echo b >b && q add b && q commit -qm b && q push -q -u origin feat/7-x 2>/dev/null)
echo c >c; q add c; q commit -qm c; q push -q origin main 2>/dev/null

mkdir -p "$T/bin"
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  "pr view 7 --json state,headRefName,baseRefName,labels,body")
    # $T/prlabels (a JSON array of {name}) and $T/prbody (the text above `## Review`) override the defaults
    jq -nc --argjson l "$(cat "$T/prlabels" 2>/dev/null || echo '[]')" --arg b "$(cat "$T/prbody" 2>/dev/null || echo 'Closes #70')" \
      '{state: "OPEN", headRefName: "feat/7-x", baseRefName: "main", labels: $l, body: ($b + "\n## Review\nroute: lead · effort: low · by: sonnet\nlows: 0\n")}' ;;
  "pr checks 7 --json name")
    if [ -f "$T/namesfail" ]; then rm -f "$T/namesfail"; echo "HTTP 502" >&2; exit 1; fi # unreadable once
    if [ -f "$T/lenseq" ]; then l=$(head -1 "$T/lenseq"); tail -n +2 "$T/lenseq" >"$T/lenseq.t"; mv "$T/lenseq.t" "$T/lenseq"
    elif [ -f "$T/checks" ]; then l=$(jq length "$T/checks"); else echo "no checks reported on the 'x' branch" >&2; exit 1; fi
    jq -nc --argjson n "$l" '[range($n) | {name: "c\(.)"}]'; exit 8 ;; # gh exits non-zero on pending/failed checks, JSON stays valid
  "pr checks 7 --json name,bucket") [ -f "$T/checks" ] || { echo "no checks reported on the 'x' branch" >&2; exit 1; }; cat "$T/checks" ;;
  "pr view 7 --json files"*) printf 'b\t1\t0\n' ;;
  "pr view 7 --json headRefOid"*) if [ -f "$T/stalehead" ]; then echo 0000stale; else git -C "$R/origin.git" rev-parse refs/heads/feat/7-x; fi ;;
  "pr view 7 --json state,headRefOid") printf '{"state":"MERGED","headRefOid":"abc"}' ;;
  "pr view 7 --json state,headRefName,headRefOid,isCrossRepository") printf '{"state":"MERGED","headRefName":"feat/7-x","headRefOid":"%s"}' "$(cat "$OIDFILE")" ;;
  "pr list --state all --head feat/7-x"*) [ ! -f "$T/ghfail" ] || exit 1; printf '[{"number":7,"state":"MERGED","headRefOid":"%s"}]' "$(cat "$OIDFILE")" ;;
  "pr list --state open --base"*) : ;;
  "pr view 7 --json body"*) printf 'Closes #70\n' ;;
  "issue view 70 --json labels"*) cat "$T/ilabels" 2>/dev/null || : ;;
  "issue view 71 --json labels"*) : ;;
  "repo view --json nameWithOwner"*) echo acme/widgets ;; # the origin here is a local path: gh names the repo (decide.sh, rounds.sh)
  *) echo "gh stub: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/gh"
export OIDFILE="$T/oid" T R MERGE_PR_HEAD_POLLS=2 MERGE_PR_POLL_SECS=0
git -C "$R/wt" rev-parse HEAD >"$OIDFILE"
export PATH="$T/bin:$PATH" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# I3: verify fails after the local merge; a rerun must still verify and push.
touch "$R/wt/FAILVERIFY"
bash "$DIR/merge-pr.sh" prep 7 >/dev/null 2>&1; eq "prep stops on failed verify" "$?" 64
rm "$R/wt/FAILVERIFY"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "rerun verifies and pushes" "$rc:$(printf '%s' "$out" | grep -c verify-ok)" "0:1"
git -C "$R/main" fetch -q origin
eq "remote head contains main" "$(git -C "$R/main" merge-base --is-ancestor origin/main origin/feat/7-x && echo yes)" "yes"

# CI checks: prep refuses on failed, waits on pending, honours WF_REQUIRED_CHECKS.
ck() { printf '%s' "$1" >"$T/checks"; out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?; }
ck '[{"name":"CI / quality","bucket":"fail"},{"name":"lint","bucket":"pass"}]'
eq "ci failed refuses" "$rc:$(printf '%s' "$out" | grep -c 'CI: failed check(s): CI / quality')" "1:1"
eq "ci failed: no ready line" "$(printf '%s' "$out" | grep -c '^ready:')" 0
ck '[{"name":"CI / quality","bucket":"cancel"}]'
eq "ci cancelled refuses" "$rc" 1
rm "$T/checks"
echo 'WF_REQUIRED_CHECKS="CI / quality"' >>"$R/main/.claude/issue-workflow.sh"
ck '[{"name":"other","bucket":"pass"}]'
eq "required check not reported waits" "$rc:$(printf '%s' "$out" | grep -c 'WAIT #7: CI pending: CI / quality(not reported)')" "2:1"
ck '[{"name":"CI / quality","bucket":"pending"}]'
eq "pending waits, no ready line" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "2:0"
ck '[{"name":"CI / quality","bucket":"pass"},{"name":"flaky","bucket":"fail"}]'
eq "required subset ignores other failure" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
echo 'WF_REQUIRED_CHECKS="CI / quality, build [linux],"' >>"$R/main/.claude/issue-workflow.sh"
mkdir -p "$R/main/b"; : >"$R/main/build l"
ck '[{"name":"CI / quality","bucket":"pass"},{"name":"build [linux]","bucket":"pass"}]'
eq "several names, trimmed, glob chars literal, trailing comma" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
ck '[{"name":"CI / quality","bucket":"pass"}]'
eq "second required name missing waits" "$rc:$(printf '%s' "$out" | grep -c 'build \[linux\](not reported)')" "2:1"
sed -i.bak '$d' "$R/main/.claude/issue-workflow.sh"; rm -f "$R/main/.claude/issue-workflow.sh.bak" "$R/main/build l"; rmdir "$R/main/b"
ck 'not json'
eq "unreadable output fails closed" "$rc" 64
sed -i.bak '$d' "$R/main/.claude/issue-workflow.sh"; rm -f "$R/main/.claude/issue-workflow.sh.bak"
ck '[{"name":"CI / quality","bucket":"pass"},{"name":"s","bucket":"skipping"}]'
eq "all pass/skipping is ready" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
rm "$T/checks"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); eq "no checks reported is ready" "$?:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"

# #9: a failed check of a head prep replaces is no refusal; the pushed head's checks decide.
FAILCK='[{"name":"e2e","bucket":"cancel"}]'
echo e >e; q add e; q commit -qm e; q push -q origin main 2>/dev/null
ck "$FAILCK"
eq "behind + failed check: merges, pushes, then refuses" "$rc:$(printf '%s' "$out" | grep -c 'behind origin/main: merging'):$(printf '%s' "$out" | grep -c 'NOT READY #7')" "1:1:1"
git -C "$R/main" fetch -q origin
eq "behind + failed check: the merged head was pushed" "$(git -C "$R/main" merge-base --is-ancestor origin/main origin/feat/7-x && echo yes)" yes
ck "$FAILCK"
eq "up to date + failed check: refuses, no verify" "$rc:$(printf '%s' "$out" | grep -c 'CI: failed check(s): e2e'):$(printf '%s' "$out" | grep -c verify-ok)" "1:1:0"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "up to date + passing check: ready" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
echo f >f; q add f; q commit -qm f; q push -q origin main 2>/dev/null
touch "$T/stalehead"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "pushed head not reported yet: WAIT, no ready line" "$rc:$(printf '%s' "$out" | grep -c 'WAIT #7: GitHub has not reported the pushed head'):$(printf '%s' "$out" | grep -c '^ready:')" "2:1:0"
# a rerun without a push still waits for the PR head to match (the WAIT above must not be skipped on the rerun)
ck '[{"name":"e2e","bucket":"pass"}]'
eq "rerun with a stale head still WAITs (no push this time)" "$rc:$(printf '%s' "$out" | grep -c 'has not reported the pushed head')" "2:1"
rm "$T/stalehead"
# a pushed head with fewer checks registered than the old head had: WAIT, and the rerun WAITs too (never a pass)
echo g2 >g2; q add g2; q commit -qm g2; q push -q origin main 2>/dev/null
printf '3\n1\n' >"$T/lenseq"
ck '[]'
eq "pushed head missing check names the old head had: WAIT" "$rc:$(printf '%s' "$out" | grep -c 'has not registered c1, c2 on the pushed head'):$(printf '%s' "$out" | grep -c '^ready:')" "2:1:0"
eq "#14 the record names the old head's checks" "$(sed -n 1p "$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-expect" | cut -d' ' -f3):$(tail -n +2 "$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-expect" | tr '\n' ' ')" "known:c0 c1 c2 "
printf '1\n' >"$T/lenseq"
ck '[]'
eq "rerun after that WAIT waits too" "$rc:$(printf '%s' "$out" | grep -c 'has not registered c1, c2')" "2:1"
printf '3\n' >"$T/lenseq"
ck '[]'
eq "all checks registered: past the guard" "$rc:$(printf '%s' "$out" | grep -c 'has not registered')" "0:0"
rm -f "$T/lenseq"
# #48: a pushed, up-to-date head prep never verified (the lead ran part of the suite) is verified; a rerun skips it
(cd "$R/wt" && echo l1 >l1 && q add l1 && q commit -qm l1 && q push -q 2>/dev/null)
touch "$R/wt/FAILVERIFY"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 up to date, pushed, unverified, verify fails: exit 64, no ready" "$rc:$(printf '%s' "$out" | grep -c 'verify failed on the head'):$(printf '%s' "$out" | grep -c '^ready:')" "64:1:0"
rm "$R/wt/FAILVERIFY"
pushed=$(git -C "$R/origin.git" rev-parse refs/heads/feat/7-x)
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 up to date, pushed, unverified: verifies, pushes nothing, ready" "$rc:$(printf '%s' "$out" | grep -c verify-ok):$(printf '%s' "$out" | grep -c 'nothing to push'):$(printf '%s' "$out" | grep -c '^ready:')" "0:1:1:1"
eq "#48 nothing pushed" "$(git -C "$R/origin.git" rev-parse refs/heads/feat/7-x)" "$pushed"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 rerun on the same head: no verify, says so" "$rc:$(printf '%s' "$out" | grep -c verify-ok):$(printf '%s' "$out" | grep -c "verified before by prep: $(git -C "$R/wt" rev-parse --short HEAD)")" "0:0:1"
(cd "$R/wt" && echo l2 >l2 && q add l2 && q commit -qm l2 && q push -q 2>/dev/null)
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 a new commit on the head is verified again" "$rc:$(printf '%s' "$out" | grep -c verify-ok)" "0:1"
(cd "$R/wt" && echo l2b >l2b && q add l2b && q commit -qm l2b && q push -q 2>/dev/null)
touch "$T/mkcov"; ck '[{"name":"e2e","bucket":"pass"}]'; ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 files verify itself creates do not block the record" "$rc:$(printf '%s' "$out" | grep -c 'verified before by prep')" "0:1"
(cd "$R/wt" && echo l2c >l2c && q add l2c && q commit -qm l2c && q push -q 2>/dev/null)
ck '[{"name":"e2e","bucket":"pass"}]'; ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 ... also on the next head with the earlier output still there" "$rc:$(printf '%s' "$out" | grep -c 'verified before by prep')" "0:1"
rm -f "$T/mkcov" "$R/wt/cov.out"
(cd "$R/wt" && echo l2d >l2d && q add l2d && q commit -qm l2d && q push -q 2>/dev/null)
touch "$T/rewrite"; ck '[{"name":"e2e","bucket":"pass"}]'; rm -f "$T/rewrite"
eq "#48 a verify that rewrites a tracked file is not recorded" "$rc:$(printf '%s' "$out" | grep -c 'this verify is not recorded')" "0:1"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 ... a tracked change before an unchanging verify is recorded (setup rewrote a lockfile)" "$(printf '%s' "$out" | grep -c verify-ok):$(printf '%s' "$out" | grep -c 'this verify is not recorded')" "1:0"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 ... the rerun on the same head and the same dirty tree skips" "$(printf '%s' "$out" | grep -c verify-ok):$(printf '%s' "$out" | grep -c 'verified before by prep')" "0:1"
echo more >>"$R/wt/a"
ck '[{"name":"e2e","bucket":"pass"}]'
eq "#48 ... another tracked change on the same head is verified again" "$(printf '%s' "$out" | grep -c verify-ok)" "1"
git -C "$R/wt" checkout -q -- a
# #14: no check reported on a young head while .github/workflows has workflows: WAIT; old head, no workflows or WF_NO_WAIT_CI: as before
mkdir -p "$R/wt/.github/workflows"; printf '# not before pull_request merges\non: [push, pull_request_review] # pull_request later\njobs:\n  r:\n    if: github.event_name == '"'pull_request'"' || github.event.pull_request.number\n' >"$R/wt/.github/workflows/rel.yml"
(cd "$R/wt" && q add .github && q commit -qm rel && q push -q 2>/dev/null)
rm -f "$T/checks"; out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 a workflow that never runs on PRs: no WAIT" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
printf 'on: [pull_request]\n' >"$R/wt/.github/workflows/draft.yml"
(cd "$R/wt" && echo l5 >l5 && q add l5 && q commit -qm l5 && q push -q 2>/dev/null)
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 an untracked pull_request workflow arms nothing; untracked files do not block the record" "$rc:$(printf '%s' "$out" | grep -c '^ready:'):$(printf '%s' "$out" | grep -c 'this verify is not recorded')" "0:1:0"
printf 'on:\n  pull_request_target:\n' >"$R/wt/.github/workflows/draft.yml"
(cd "$R/wt" && q add .github && q commit -qm ci && q push -q 2>/dev/null)
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 a pull_request_target workflow arms the no-check WAIT" "$rc:$(printf '%s' "$out" | grep -c 'no check registered on head')" "2:1"
printf 'on: [pull_request]\n' >"$R/wt/.github/workflows/draft.yml"
(cd "$R/wt" && q add .github && q commit -qm ci2 && q push -q 2>/dev/null)
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 fresh head (lead's push), no check, a pull_request workflow: WAIT" "$rc:$(printf '%s' "$out" | grep -c "WAIT #7: no check registered on head $(git -C "$R/wt" rev-parse --short HEAD) yet"):$(printf '%s' "$out" | grep -c '^ready:')" "2:1:0"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 ... a rerun inside the window waits too" "$rc" 2
touch "$T/namesfail"; out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 checks unreadable inside the window: WAIT with gh's reason, not a hard failure" "$rc:$(printf '%s' "$out" | grep -c 'cannot read the checks of the head yet'):$(printf '%s' "$out" | grep -c 'HTTP 502')" "2:1:1"
echo "$(git -C "$R/wt" rev-parse HEAD)" >"$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-seen"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 a prep-seen without a time restarts the window" "$rc:$(printf '%s' "$out" | grep -c 'no check registered on head')" "2:1"
echo "$(git -C "$R/wt" rev-parse HEAD) 9999999999" >"$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-seen"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1)
eq "#14 a prep-seen time in the future restarts the window" "$(cut -d' ' -f2 "$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-seen" | cut -c1-2)" "$(date +%s | cut -c1-2)"
echo 'WF_NO_WAIT_CI=1' >>"$R/main/.claude/issue-workflow.sh"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
sed -i.bak '$d' "$R/main/.claude/issue-workflow.sh"; rm -f "$R/main/.claude/issue-workflow.sh.bak"
eq "#14 ... WF_NO_WAIT_CI=1: no WAIT" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
(cd "$R/wt" && echo l4 >l4 && q add l4 && GIT_COMMITTER_DATE="@$(($(date +%s) - 3600)) +0000" q commit -qm l4 && q push -q 2>/dev/null)
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 an old commit pushed just now: the window starts when prep first sees it" "$rc:$(printf '%s' "$out" | grep -c 'no check registered on head')" "2:1"
echo "$(git -C "$R/wt" rev-parse HEAD) $(($(date +%s) - 700))" >"$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-seen"
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 seen more than 10 min ago, no check: ready as before" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
echo m1 >m1; q add m1; q commit -qm m1; q push -q origin main 2>/dev/null
touch "$T/namesfail"; out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 old head's checks unreadable before the push: pushes, records unknown, no-check WAIT still applies" "$rc:$(sed -n 1p "$(git -C "$R/wt" rev-parse --absolute-git-dir)/prep-expect" | cut -d' ' -f3):$(printf '%s' "$out" | grep -c 'no check registered on head')" "2:unknown:1"
(cd "$R/wt" && q rm -rq .github && q commit -qm noci && q push -q 2>/dev/null)
out=$(bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "#14 no workflow files: no check reads as ready" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
# remote head ahead of the worktree (gh pr update-branch): fast-forward instead of a failed push
git clone -q "$R/origin.git" "$R/other" 2>/dev/null; git -C "$R/other" checkout -q feat/7-x
echo g >"$R/other/g"; q -C "$R/other" add g; q -C "$R/other" commit -qm g; q -C "$R/other" push -q origin feat/7-x 2>/dev/null
ck '[{"name":"e2e","bucket":"pass"}]'
eq "remote ahead: fast-forwards and is ready" "$rc:$(printf '%s' "$out" | grep -c '^ready:'):$([ -f "$R/wt/g" ] && echo ff)" "0:1:ff"
# diverged: local commit and a different remote commit
(cd "$R/wt" && echo h >h && q add h && q commit -qm h)
echo i >"$R/other/i"; q -C "$R/other" add i; q -C "$R/other" commit -qm i; q -C "$R/other" push -q origin feat/7-x 2>/dev/null
bash "$DIR/merge-pr.sh" prep 7 >"$T/o" 2>&1; rc=$?
eq "diverged: exit 64, names the cause, nothing pushed" "$rc:$(grep -c 'have diverged' "$T/o"):$(git -C "$R/origin.git" rev-parse refs/heads/feat/7-x | cut -c1-7)" "64:1:$(git -C "$R/other" rev-parse --short=7 HEAD)"
git -C "$R/wt" fetch -q origin; git -C "$R/wt" reset -q --hard origin/feat/7-x
rm -rf "$R/other"; rm -f "$T/checks"

# #11 item 4: prep warns when the coordinator stands in the PR's worktree
out=$(cd "$R/wt" && bash "$DIR/merge-pr.sh" prep 7 2>&1)
eq "prep warns about a cwd inside the PR worktree" "$(printf '%s' "$out" | grep -c "WARN: cwd is the PR's worktree")" 1
out=$(cd "$R/main" && bash "$DIR/merge-pr.sh" prep 7 2>&1)
eq "prep: no warning from the main checkout" "$(printf '%s' "$out" | grep -c "WARN: cwd")" 0

# M1: a conflict aborts the merge and leaves the worktree clean.
echo d >d; q add d; q commit -qm d; q push -q origin main 2>/dev/null
(cd "$R/wt" && echo conflict >d && q add d && q commit -qm d2 && q push -q 2>/dev/null)
bash "$DIR/merge-pr.sh" prep 7 >/dev/null 2>&1; rc=$?
eq "conflict aborts the merge" "$rc:$(git -C "$R/wt" rev-parse -q --verify MERGE_HEAD >/dev/null && echo mid || echo clean)" "64:clean"

# #15: a conflict limited to WF_REGEN_GLOBS is resolved by the base's version plus wf_regen; anything else aborts as M1.
# Start from the M1 state resolved: the PR head contains main, so each case below makes exactly one new conflict.
(cd "$R/wt" && q merge -q -X theirs --no-edit origin/main >/dev/null 2>&1 && q push -q 2>/dev/null)
CFG="$R/main/.claude/issue-workflow.sh"; cp "$CFG" "$T/cfg.orig"
regen_cfg() { cp "$T/cfg.orig" "$CFG"; cat >>"$CFG" <<'CFGEOF'
WF_REGEN_GLOBS=('snap/**')
wf_regen() { echo "$*" >>"$T/regen.log"; [ ! -f "$T/regenfail" ] || return 1; [ ! -f "$T/regenout" ] || echo x >>a
  [ ! -f "$T/regennew" ] || echo n >snap/new.png; [ ! -f "$T/regenstray" ] || echo s >stray.txt
  [ -f "$T/regennoop" ] || for f; do echo "regen $(cat "$f")" >"$f"; done
  [ ! -f "$T/regencommit" ] || { echo y >>a; git commit -qam self; }; }
wf_install() { echo install >>"$T/regen.log"; [ ! -f "$T/lockrw" ] || echo rw >>package-lock.json; }
CFGEOF
}
k=0
conflict() { # conflict <path>...: main and the PR head both change each path differently
  k=$((k + 1)); local p
  for p; do mkdir -p "$R/main/$(dirname "$p")"; echo "main-$k" >"$R/main/$p"; done
  q -C "$R/main" add -A -- "$@"; q -C "$R/main" commit -qm "main $k"; q -C "$R/main" push -q origin main 2>/dev/null
  for p; do mkdir -p "$R/wt/$(dirname "$p")"; echo "wt-$k" >"$R/wt/$p"; done
  (cd "$R/wt" && q add -A -- "$@" && q commit -qm "wt $k" && q push -q 2>/dev/null)
  git -C "$R/main" fetch -q origin; pushed_before=$(git -C "$R/main" rev-parse origin/feat/7-x); head_before=$(git -C "$R/wt" rev-parse HEAD)
}
rp() { rm -f "$T/regen.log"; out=$(cd "$R/main" && bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?; git -C "$R/main" fetch -q origin; }
clean_state() { git -C "$R/wt" rev-parse -q --verify MERGE_HEAD >/dev/null && echo mid || echo clean; }
pushed() { [ "$(git -C "$R/main" rev-parse origin/feat/7-x)" = "$pushed_before" ] && echo no || echo yes; }
unpushed_reset() { # resolve to main's side by hand (also a modify/delete) and push, so the next case starts up to date
  (cd "$R/wt" && { q merge -q -X theirs --no-edit origin/main >/dev/null 2>&1 || { git checkout -q origin/main -- . && q commit -qm resolve; }; } && q push -q 2>/dev/null); }

# default config (no WF_REGEN_GLOBS, no wf_regen): a PNG-only conflict aborts as today
conflict snap/a.png; rp
eq "regen off: conflict aborts as today" "$rc:$(clean_state):$(printf '%s' "$out" | grep -c 'merge conflict with origin/main'):$(pushed)" "64:clean:1:no"
unpushed_reset

regen_cfg
conflict snap/a.png snap/b.png; rp
eq "regen: prep goes on and is ready" "$rc:$(printf '%s' "$out" | grep -c '^ready:')" "0:1"
eq "regen: names the regenerated files" "$(printf '%s' "$out" | grep -c '^regenerated after a conflict limited to WF_REGEN_GLOBS: snap/a.png snap/b.png$')" 1
eq "regen: wf_regen got the conflicted paths" "$(cat "$T/regen.log")" "snap/a.png snap/b.png"
eq "regen: wf_regen started from the base's version" "$(git -C "$R/wt" show HEAD:snap/a.png)" "regen main-$k"
eq "regen: a merge commit then one regenerate commit" "$(git -C "$R/wt" log -1 --format=%p HEAD~1 | wc -w | tr -d ' '):$(git -C "$R/wt" log -1 --format=%s)" "2:chore: regenerate snap/a.png snap/b.png after merging origin/main (merge-pr.sh prep)"
eq "regen: verified and pushed" "$(printf '%s' "$out" | grep -c verify-ok):$(git -C "$R/main" rev-parse origin/feat/7-x)" "1:$(git -C "$R/wt" rev-parse HEAD)"
rp; eq "regen: a rerun is up to date, no second regen" "$rc:$([ -f "$T/regen.log" ] && echo ran || echo none)" "0:none"

# a conflict outside the globs too: abort as today, wf_regen never runs
conflict snap/a.png d; rp
eq "regen: a conflict outside the globs aborts" "$rc:$(clean_state):$([ -f "$T/regen.log" ] && echo ran || echo none):$(pushed)" "64:clean:none:no"
unpushed_reset

# wf_regen fails: merge undone, nothing pushed
conflict snap/a.png; touch "$T/regenfail" "$T/regennew"; rp; rm -f "$T/regenfail" "$T/regennew"
eq "regen fails: dies naming the hook, head reset, nothing pushed" "$rc:$(printf '%s' "$out" | grep -c 'wf_regen failed'):$(git -C "$R/wt" rev-parse HEAD):$(pushed)" "64:1:$head_before:no"
eq "regen fails: tree clean, no stray new baseline" "$(git -C "$R/wt" status --porcelain)" ""
unpushed_reset

# wf_regen touches a tracked file outside the globs: reset, named
conflict snap/a.png; touch "$T/regenout"; rp; rm -f "$T/regenout"
eq "regen writes outside the globs: dies naming the file, head reset" "$rc:$(printf '%s' "$out" | grep -c 'outside WF_REGEN_GLOBS: a'):$(git -C "$R/wt" rev-parse HEAD):$(pushed)" "64:1:$head_before:no"
eq "regen writes outside the globs: tree clean" "$(git -C "$R/wt" status --porcelain --untracked-files=no)" ""
unpushed_reset

# a new baseline inside the globs is committed, an untracked file outside them is left alone
conflict snap/a.png; touch "$T/regennew" "$T/regenstray"; rp; rm -f "$T/regennew" "$T/regenstray"
eq "regen: new baseline committed, stray file left untracked" "$rc:$(git -C "$R/wt" ls-files snap/new.png):$(git -C "$R/wt" status --porcelain)" "0:snap/new.png:?? stray.txt"
rm -f "$R/wt/stray.txt"

# wf_regen changes nothing: the merge commit alone
conflict snap/a.png; touch "$T/regennoop"; rp; rm -f "$T/regennoop"
eq "regen no-op: only the merge commit" "$rc:$(git -C "$R/wt" log -1 --format=%p HEAD | wc -w | tr -d ' '):$(git -C "$R/wt" show HEAD:snap/a.png)" "0:2:main-$k"

# modify/delete on a glob path (no base version): abort as today
k=$((k + 1)); echo "main-$k" >"$R/main/snap/a.png"; q -C "$R/main" commit -qam "main $k"; q -C "$R/main" push -q origin main 2>/dev/null
(cd "$R/wt" && q rm -q snap/a.png && q commit -qm "wt $k" && q push -q 2>/dev/null)
git -C "$R/main" fetch -q origin; pushed_before=$(git -C "$R/main" rev-parse origin/feat/7-x); rp
eq "regen: a delete on one side aborts as today" "$rc:$(clean_state):$([ -f "$T/regen.log" ] && echo ran || echo none):$(pushed)" "64:clean:none:no"
unpushed_reset

# tracked local changes in the worktree: no regen path (the reset must never drop them), and prep says why
conflict snap/a.png; echo local >>"$R/wt/b"; rp
eq "regen: a dirty worktree aborts as today, local change kept" "$rc:$([ -f "$T/regen.log" ] && echo ran || echo none):$(git -C "$R/wt" diff --name-only)" "64:none:b"
eq "regen: a dirty worktree is named as the reason" "$(printf '%s' "$out" | grep -c 'regen skipped: tracked local changes')" 1
git -C "$R/wt" checkout -q -- b; unpushed_reset
conflict snap/a.png d; echo local >>"$R/wt/b"; rp
eq "regen: no skip note when the conflict is outside the globs anyway" "$rc:$(printf '%s' "$out" | grep -c 'regen skipped')" "64:0"
git -C "$R/wt" checkout -q -- b; unpushed_reset

# an untracked file inside the globs from before prep (a local --update-snapshots run): never deleted, never committed
conflict snap/a.png; echo mine >"$R/wt/snap/local.png"; rp
eq "regen: an untracked glob file before prep aborts as today, file kept" "$rc:$([ -f "$T/regen.log" ] && echo ran || echo none):$(cat "$R/wt/snap/local.png"):$(printf '%s' "$out" | grep -c 'regen skipped: untracked files inside WF_REGEN_GLOBS: snap/local.png')" "64:none:mine:1"
rm -f "$R/wt/snap/local.png"; unpushed_reset
conflict snap/a.png; echo mine >"$R/wt/snap/ü local.png"; rp
eq "regen: a non-ASCII untracked glob file is seen too" "$rc:$([ -f "$T/regen.log" ] && echo ran || echo none):$(cat "$R/wt/snap/ü local.png")" "64:none:mine"
rm -f "$R/wt/snap/ü local.png"; unpushed_reset

# wf_regen commits by itself: undone, nothing pushed
conflict snap/a.png; touch "$T/regencommit"; rp; rm -f "$T/regencommit"
eq "regen commits by itself: dies, head reset, nothing pushed" "$rc:$(printf '%s' "$out" | grep -c 'wf_regen moved HEAD'):$(git -C "$R/wt" rev-parse HEAD):$(pushed)" "64:1:$head_before:no"
unpushed_reset

# the base brings a package.json change: wf_install runs before wf_regen, once; a lockfile it rewrites is not wf_regen's
# change and is not committed (as after prep's own install)
basedep() { k=$((k + 1)); echo "main-$k" >"$R/main/snap/a.png"; echo "{\"v\":$k}" >"$R/main/package.json"; echo "lock $k" >"$R/main/package-lock.json"
  q -C "$R/main" add -A; q -C "$R/main" commit -qm "main $k"; q -C "$R/main" push -q origin main 2>/dev/null
  echo "wt-$k" >"$R/wt/snap/a.png"; (cd "$R/wt" && q commit -qam "wt $k" && q push -q 2>/dev/null)
  git -C "$R/main" fetch -q origin; pushed_before=$(git -C "$R/main" rev-parse origin/feat/7-x); head_before=$(git -C "$R/wt" rev-parse HEAD); }
basedep; touch "$T/lockrw"; rp; rm -f "$T/lockrw"
eq "regen: wf_install before wf_regen, once" "$rc:$(tr '\n' ' ' <"$T/regen.log")" "0:install snap/a.png "
eq "regen: the install's lockfile rewrite stays uncommitted" "$(git -C "$R/wt" show HEAD:package-lock.json):$(git -C "$R/wt" diff --name-only)" "lock $k:package-lock.json"
git -C "$R/wt" checkout -q -- package-lock.json
# wf_regen fails after that install: undone, and the dependencies are installed again for the pre-merge tree
basedep; touch "$T/regenfail"; rp; rm -f "$T/regenfail"
eq "regen fails after an install: reinstalled for the reset tree" "$rc:$(tr '\n' ' ' <"$T/regen.log"):$(git -C "$R/wt" rev-parse HEAD)" "64:install snap/a.png install :$head_before"
unpushed_reset
cp "$T/cfg.orig" "$CFG"

# I4: after, invoked from the PR worktree, acts on the main checkout.
git -C "$R/wt" rev-parse HEAD >"$OIDFILE" # the PR head GitHub merged
out=$(cd "$R/wt" && bash "$DIR/merge-pr.sh" after 7 "done" 2>&1)
eq "after runs in the main checkout" "$(printf '%s' "$out" | grep -o 'after-merge in main on main')" "after-merge in main on main"

# #41: after sweeps finished work. From inside the PR worktree it is the current directory: kept; the main checkout's
# own run removes it and its branches. A sweep that cannot run (gh down) never fails after.
eq "after hands the hook the coordinator's directory (WF_KEEP_CWD)" "$(printf '%s' "$out" | grep -o 'keep=.*')" "keep=$(cd "$R/wt" && pwd -P)"
eq "after kept the worktree it ran in" "$(printf '%s' "$out" | grep -c "kept .*/wt (feat/7-x): current directory")" 1
eq "after: keeping the cwd worktree is not a sweep failure" "$(printf '%s' "$out" | grep -c WARN)" 0
eq "after: remote head branch deleted although the worktree stays" "$(printf '%s' "$out" | grep -c '^deleted remote branch origin/feat/7-x')" 1
eq "after keeps the cwd worktree on disk" "$([ -d "$R/wt" ] && echo yes)" yes
touch "$T/ghfail"
out=$(cd "$R/main" && bash "$DIR/merge-pr.sh" after 7 "done" 2>&1); rc=$?
eq "failing sweep does not fail after" "$rc" 0
eq "failing sweep is reported" "$(printf '%s' "$out" | grep -c 'cannot look up the PR')" 1
eq "failing sweep kept the worktree" "$([ -d "$R/wt" ] && echo yes)" yes
rm "$T/ghfail"
out=$(cd "$R/main" && bash "$DIR/merge-pr.sh" after 7 "done" 2>&1); rc=$?
eq "after from the main checkout removes the PR worktree" "$rc:$([ -d "$R/wt" ] && echo yes || echo no)" "0:no"
eq "after removed the local branch" "$(git -C "$R/main" show-ref --verify -q refs/heads/feat/7-x && echo yes || echo no)" no
eq "remote head branch is gone" "$(git -C "$R/main" ls-remote --exit-code --heads origin feat/7-x >/dev/null 2>&1 && echo yes || echo no)" no
eq "after prints one line per removal" "$(printf '%s' "$out" | grep -c '^removed worktree\|^removed branch')" 2
# #11 item 4: a hook that removes the coordinator's directory: warned, exit code unchanged
mkdir "$R/main/scr"
out=$(cd "$R/main/scr" && WF_TEST_RM="$R/main/scr" bash "$DIR/merge-pr.sh" after 7 "done" 2>&1); rc=$?
eq "after warns when its cwd was removed, exit unchanged" "$rc:$(printf '%s' "$out" | grep -c "WARN: your working directory .*scr was removed during after: cd .*main")" "0:1"
# the sweep subcommand: dry run changes nothing
eq "sweep rejects other flags" "$(bash "$DIR/merge-pr.sh" sweep --nope >/dev/null 2>&1; echo $?)" 64
eq "sweep --dry-run via merge-pr.sh" "$(cd "$R/main" && bash "$DIR/merge-pr.sh" sweep --dry-run 2>&1 | grep -c 'dry run')" 1

# holds (docs/contract.md): on-hold on the PR or on an issue it closes refuses the merge, with the default list and with
# a config that sets its own list without it (a board client sets the label, the repo's config cannot drop it)
prep() { (cd "$R/main" && bash "$DIR/merge-pr.sh" prep 7 2>&1); }
held() { rm -f "$T/prlabels" "$T/ilabels" "$T/prbody"; "$@"; out=$(prep); rc=$?; rm -f "$T/prlabels" "$T/ilabels" "$T/prbody"; }
held eval 'echo "[{\"name\":\"on-hold\"}]" >"$T/prlabels"'
eq "prep refuses a PR labelled on-hold" "$rc:$(printf '%s' "$out" | grep -c '^hold: PR label on-hold$')" "1:1"
held eval 'echo on-hold >"$T/ilabels"'
eq "prep refuses when the closed issue is on-hold" "$rc:$(printf '%s' "$out" | grep -c '^hold: issue #70 label on-hold$')" "1:1"
echo 'WF_HOLD_LABELS="do-not-merge"' >>"$R/main/.claude/issue-workflow.sh"
held eval 'echo on-hold >"$T/ilabels"'
eq "on-hold holds also when the config's own list leaves it out" "$rc:$(printf '%s' "$out" | grep -c '^hold: issue #70 label on-hold$')" "1:1"
held eval 'echo do-not-merge >"$T/ilabels"'
eq "the config's own hold label still holds" "$rc:$(printf '%s' "$out" | grep -c '^hold: issue #70 label do-not-merge$')" "1:1"
held eval 'echo ready >"$T/ilabels"'
sed -i.bak '/^WF_HOLD_LABELS="do-not-merge"$/d' "$R/main/.claude/issue-workflow.sh"; rm -f "$R/main/.claude/issue-workflow.sh.bak"
eq "no hold label: prep goes past the refusals" "$(printf '%s' "$out" | grep -c 'NOT READY')" 0
# fix rounds (rounds.sh, subagent mode): a round in flight refuses the merge; without markers nothing changes (the cases above)
RL="$T/issue-logs/acme/widgets"; mkdir -p "$RL"
rprep() { out=$(cd "$R/main" && WF_REPO=acme/widgets bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?; }
rmark() { printf -- '- 2026-11-28T00:00Z %s\n' "$2" >>"$RL/$1.md"; }
rprep; eq "no round marker: prep goes past the refusals" "$(printf '%s' "$out" | grep -c 'NOT READY')" 0
rmark 70 "fix round 1 done: 3 fixed"
rprep; eq "worker free text about rounds refuses nothing" "$(printf '%s' "$out" | grep -c 'NOT READY')" 0
rmark 70 "round: fix 1 started abc1234 pr=6"
rprep; eq "a round of the issue's earlier PR refuses nothing" "$(printf '%s' "$out" | grep -c 'NOT READY')" 0
rmark 70 "round: fix 1 started abc1234 pr=7"
rprep; eq "prep refuses a fix round that was started and not reviewed" "$rc:$(printf '%s' "$out" | grep -c '^review: fix round 1 of #70 is still in flight (no FIXED recorded)')" "1:1"
eq "its text offers no unconditional delta skipped" "$(printf '%s' "$out" | grep -c 'delta skipped')" 0
eq "... and points to plan.sh" "$(printf '%s' "$out" | grep -c 'is still in flight.*run plan.sh')" 1
rmark 70 "round: fix 1 settled def5678 pr=7"
rprep; eq "prep refuses a settled fix round without its delta-review" "$rc:$(printf '%s' "$out" | grep -c '^review: fix round 1 (settled) of #70 has no delta-review yet')" "1:1"
rmark 70 "round: delta 1 settled open=0 pr=7"
rprep; eq "the delta marker lets prep on" "$(printf '%s' "$out" | grep -c 'NOT READY')" 0
rm -f "$RL/70.md"; printf 'Closes #70\nCloses #71\n' >"$T/prbody"; rmark 71 "round: fix 1 settled def5678"
rprep; rm -f "$T/prbody"
eq "a batch PR: a round on the second issue's log refuses too" "$rc:$(printf '%s' "$out" | grep -c '^review: fix round 1 (settled) of #70 #71 has no delta-review yet')" "1:1"
rm -f "$RL/71.md"
out=$(cd "$R/main" && WF_REPO=nope bash "$DIR/merge-pr.sh" prep 7 2>&1); rc=$?
eq "a round state that cannot be read refuses (fail closed)" "$rc:$(printf '%s' "$out" | grep -c '^review: cannot read the fix rounds of PR #7')" "1:1"
# a PR that closes no issue: `No-issue: <reason>` or a line-leading `Part of #<n>` opts out; anywhere else it does not
body() { printf '%b' "$1" >"$T/prbody"; }
noclose() { held body "$1"; printf '%s' "$out" | grep -c "no line-leading 'Closes"; }
eq "no Closes line is refused" "$(noclose 'Just a change.\n')" 1
eq "Part of #<n> at the start of a line is accepted" "$(noclose 'Summary.\nPart of #29\n')" 0
eq "Part of owner/repo#<n> is accepted" "$(noclose 'Part of acme/widgets#29 (slice 2)\n')" 0
eq "Part of in the middle of a line is refused" "$(noclose 'This is Part of #29.\n')" 1
eq "an indented or quoted Part of is refused" "$(noclose '  Part of #29\n> Part of #29\n')" 1
eq "Part of without an issue number is refused" "$(noclose 'Part of the epic\nPart of #x\n')" 1
eq "No-issue: <reason> is accepted" "$(noclose 'No-issue: an own PR of the user\n')" 0
eq "No-issue: without a reason is refused" "$(noclose 'No-issue: \n')" 1

echo "merge-pr-git: $((n - fail))/$n passed"
[ $fail = 0 ]
