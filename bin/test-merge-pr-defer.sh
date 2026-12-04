#!/usr/bin/env bash
# Tests for merge-pr.sh defer and the deferral marker in review-check (#103, offline). Run: bash bin/test-merge-pr-defer.sh
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=testkit.sh
. "$DIR/testkit.sh" # $T, isolation, pinned git, gh stub, eq
mkdir -p "$T/repo"; git -C "$T/repo" init -q; cd "$T/repo" || exit 1

# The PR body lives in $T/body (read raw, as GitHub stores it). The k-th `pr view` returns $T/body.<k> when that file
# exists (a concurrent edit between two reads). `pr edit` stores the file it gets, or $T/mangled when that exists (a
# write GitHub did not keep as sent). Issue 9 is the filed issue ($T/istate, default OPEN); issue 5 carries the
# decision comments ($T/comments, a JSON array of bodies). A file $T/fail-<what> makes that read fail.
fx_gh_stub <<'EOF'
  "pr view 7 --json state,body")
    [ -f "$T/fail-pr" ] && { echo "HTTP 502" >&2; exit 1; }
    k=$(( $(cat "$T/views" 2>/dev/null || echo 0) + 1 )); echo "$k" >"$T/views"
    f="$T/body"; [ -f "$T/body.$k" ] && f="$T/body.$k"
    jq -n --arg s "$(cat "$T/pstate" 2>/dev/null || echo OPEN)" --rawfile b "$f" '{state: $s, body: $b}' ;;
  "pr edit 7 --body-file "*)
    if [ -f "$T/mangled" ]; then cp "$T/mangled" "$T/body"; else cp "$5" "$T/body"; fi ;;
  "issue view 9 --json state")
    [ -f "$T/fail-issue" ] && { echo "HTTP 502" >&2; exit 1; }
    jq -n --arg s "$(cat "$T/istate" 2>/dev/null || echo OPEN)" '{state: $s}' ;;
  "issue view 70 --json state") jq -n '{state: "OPEN"}' ;;
  "issue view 5 --json comments")
    [ -f "$T/fail-comments" ] && { echo "HTTP 502" >&2; exit 1; }
    jq -c '{comments: [.[] | {body: .}]}' "$T/comments" ;;
EOF

RESOLVED='["<!-- decision-request D2 -->\nMerge with it deferred?", "defer it", "<!-- decision-resolved D2 -->\nResumed (D2).", "<!-- decision-resolved D3 -->\nResumed (D3)."]'
MARK='-> deferred #9 (user, #5 D2)'
reset() { # reset <body text, printf format>: a fresh PR and decision state
  rm -f "$T"/body* "$T/views" "$T/pstate" "$T/istate" "$T/mangled" "$T"/fail-* "$T/gh.log"
  # shellcheck disable=SC2059
  printf "$1" >"$T/body"; cp "$T/body" "$T/body.orig"
  printf '%s' "$RESOLVED" >"$T/comments"
}
defer() { bash "$DIR/merge-pr.sh" defer "$@" >"$T/out" 2>&1; echo $?; }
edits() { cat "$T/gh.log" 2>/dev/null | grep -c "pr edit"; }
has() { n=$((n + 1)); grep -qF -- "$2" "$T/out" || { fail=$((fail + 1)); echo "FAIL [$1] want '$2' in: $(cat "$T/out")"; }; }
same() { n=$((n + 1)); cmp -s "$T/body" "$T/body.orig" || { fail=$((fail + 1)); echo "FAIL [$1] body changed"; }; }

BODY='## Summary\nAdds a thing.\n\n## Acceptance criteria\n- [x] a (`- [medium] example -> open`)\n\nCloses #70\n\n## Review\nroute: reviewer · by: opus\n- [high] y (b.sh:2) -> fixed abc123\n- [medium] races on resume (a.sh:10) -> open\nlows: 1 (naming)\n\n## Notes\n- [medium] quoted elsewhere -> open\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)'

# success: only the one line's suffix changes, the rest byte for byte (no trailing newline, as GitHub stores it)
reset "$BODY"
eq "defer one open line" "$(defer 7 9 5 D2)" 0
# shellcheck disable=SC2059
printf "$(printf '%s' "$BODY" | sed 's/(a.sh:10) -> open/(a.sh:10) -> deferred #9 (user, #5 D2)/')" >"$T/want"
eq "whole body: only that line changed" "$(cmp -s "$T/body" "$T/want" && echo same || diff "$T/want" "$T/body")" same
eq "one write" "$(edits)" 1
has "names the line" "races on resume"
eq "review-check passes the deferred body" "$(bash "$DIR/merge-pr.sh" review-check "$T/body" --route reviewer >/dev/null 2>&1; echo $?)" 0

# repeated call (a lost session reruns it): no write, exit 0
cp "$T/body" "$T/body.orig"; : >"$T/gh.log"
eq "rerun is a no-op" "$(defer 7 9 5 D2)" 0
has "rerun says so" "already deferred"
eq "rerun writes nothing" "$(edits)" 0
same "rerun keeps the body"
# a rerun with another target for the deferred line refuses
eq "already deferred elsewhere" "$(defer 7 9 5 D3 'races on')" 1
has "elsewhere names it" "deferred to another issue or decision"
eq "elsewhere writes nothing" "$(edits)" 0

# CRLF body (edited in the web UI): the CR stays, the marker goes before it
reset '## Review\r\nroute: lead · by: opus\r\n- [medium] x (a.sh:1) -> open \r\nlows: 0\r\n'
eq "crlf body" "$(defer 7 9 5 D2)" 0
eq "crlf kept" "$(cat "$T/body" | od -c | tr -s ' ' | grep -c '\\r')" "$(cat "$T/body.orig" | od -c | tr -s ' ' | grep -c '\\r')"
eq "crlf marker" "$(tr -d '\r' <"$T/body" | grep -c -- "x (a.sh:1) $MARK\$")" 1

# several open lines: <text> picks one; none or an ambiguous text refuses
TWO='## Review\nroute: lead · by: opus\n- [medium] alpha (a.sh:1) -> open\n- [critical] beta [x] (b.sh:2) -> open\nlows: 0\n'
reset "$TWO"
eq "two open, no text" "$(defer 7 9 5 D2)" 1
has "two open lists them" "beta [x]"
eq "two open: nothing written" "$(edits)" 0
eq "ambiguous text" "$(defer 7 9 5 D2 '.sh:')" 1
eq "text matching none" "$(defer 7 9 5 D2 'gamma')" 1
eq "text is a fixed string, not a regex" "$(defer 7 9 5 D2 'beta [x]')" 0
eq "picked line deferred" "$(grep -c -- "beta \[x\] (b.sh:2) $MARK\$" "$T/body")" 1
eq "other line still open" "$(grep -c -- 'alpha (a.sh:1) -> open$' "$T/body")" 1
cp "$T/body" "$T/body.orig"; : >"$T/gh.log"
eq "rerun without text, another line still open" "$(defer 7 9 5 D2)" 1
has "names the still open line" "alpha (a.sh:1)"
eq "still open: nothing written" "$(edits)" 0
same "still open: body kept"
eq "second line, same decision, by text" "$(defer 7 9 5 D2 alpha)" 0
eq "both deferred" "$(grep -c -- "$MARK\$" "$T/body")" 2

# a <text> with a backslash matches as a fixed string
reset '## Review\nroute: lead · by: opus\n- [medium] path C:\\tmp\\x (a.sh:1) -> open\n- [medium] other (b.sh:1) -> open\n'
eq "backslash text" "$(defer 7 9 5 D2 'C:\tmp\x')" 0
eq "backslash line deferred" "$(grep -c -- "tmp.x (a.sh:1) $MARK\$" "$T/body")" 1

# only ## Review counts: no open line there, an open line elsewhere stays
reset '## Review\nroute: lead · by: opus\n- [high] y -> fixed abc\nlows: 0\n\n## Notes\n- [medium] z -> open\n'
eq "no open line in the section" "$(defer 7 9 5 D2)" 1
has "no open line message" "no -> open"
same "notes untouched"

# misuse of the write command: each refuses and writes nothing
reset "$BODY"
eq "usage: no args" "$(defer)" 64
eq "usage: pr not numeric" "$(defer x 9 5 D2)" 64
eq "usage: issue not numeric" "$(defer 7 '#9' 5 D2)" 64
eq "usage: decision issue missing" "$(defer 7 9)" 64
eq "usage: bad decision id" "$(defer 7 9 5 2)" 64
eq "usage: bad decision id letters" "$(defer 7 9 5 Dx)" 64
eq "usage: nothing read" "$(grep -c . "$T/gh.log" 2>/dev/null || echo 0)" 0
echo MERGED >"$T/pstate"
eq "pr not open" "$(defer 7 9 5 D2)" 1
has "pr not open says so" "not open"
rm -f "$T/pstate"
reset 'Closes #70\nno review here\n'
eq "no review section" "$(defer 7 9 5 D2)" 1
has "no review message" "## Review"
reset "$BODY"; echo CLOSED >"$T/istate"
eq "filed issue closed" "$(defer 7 9 5 D2)" 1
has "filed issue message" "#9 is not an open issue"
reset "$BODY"
eq "defer to the issue the PR closes" "$(defer 7 70 5 D2)" 1
has "closed-by-PR message" "closes #70"
# #145: `Fixes other/lib#9` closes another repo's #9, not this repo's: deferring to local #9 is fine; `acme/widgets#9` is ours
X='Closes #70\nFixes other/lib#9'; reset "${BODY/Closes #70/$X}"
eq "defer to a number the PR closes only in another repo" "$(WF_REPO=acme/widgets defer 7 9 5 D2)" 0
X='Closes #70\nFixes ACME/widgets#9'; reset "${BODY/Closes #70/$X}"
eq "defer to an issue the PR closes as owner/repo#n of its own repo" "$(WF_REPO=acme/widgets defer 7 9 5 D2)" 1
has "closed-by-PR message (qualified)" "closes #9"
reset "$BODY"; printf '%s' '["<!-- decision-request D2 -->\nMerge with it deferred?"]' >"$T/comments"
eq "decision not answered" "$(defer 7 9 5 D2)" 1
has "decision message" "D2 on #5 is not answered"
reset "$BODY"; printf '%s' '["<!-- decision-resolved D21 -->\nResumed (D21)."]' >"$T/comments"
eq "D2 is not D21" "$(defer 7 9 5 D2)" 1
for w in pr issue comments; do
  reset "$BODY"; : >"$T/fail-$w"
  eq "read fails: $w" "$(defer 7 9 5 D2)" 1
done
eq "no write after failed reads" "$(edits)" 0
same "body unchanged after failed reads"

# a concurrent edit between the first read and the write: refuse
reset "$BODY"; printf 'Closes #70\n## Review\nroute: reviewer · by: opus\n- [medium] new finding -> open\n' >"$T/body.2"
eq "concurrent edit" "$(defer 7 9 5 D2)" 1
has "concurrent message" "changed while"
eq "concurrent: nothing written" "$(edits)" 0

# the write did not stick: read back and say so
reset "$BODY"; printf 'something else' >"$T/mangled"
eq "read-back mismatch" "$(defer 7 9 5 D2)" 1
has "read-back message" "read back"

# review-check: only the exact deferral marker passes
rcb() { printf "$1" >"$T/rc"; bash "$DIR/merge-pr.sh" review-check "$T/rc" >"$T/out" 2>&1; echo $?; }
H='## Review\nroute: lead · by: opus\n'
eq "rc: exact marker" "$(rcb "$H- [medium] x (a:1) -> deferred #9 (user, #5 D2)\nlows: 0\n")" 0
eq "rc: marker with CR" "$(rcb "$H- [medium] x (a:1) -> deferred #9 (user, #5 D2)\r\nlows: 0\n")" 0
eq "rc: bare deferred" "$(rcb "$H- [medium] x (a:1) -> deferred\n")" 1
has "rc: malformed message" "malformed deferral"
eq "rc: no user" "$(rcb "$H- [high] x -> deferred #9 (#5 D2)\n")" 1
eq "rc: no decision id" "$(rcb "$H- [critical] x -> deferred #9 (user, #5)\n")" 1
eq "rc: trailing text" "$(rcb "$H- [medium] x -> deferred #9 (user, #5 D2) later\n")" 1
eq "rc: fixed and dismissed unchanged" "$(rcb "$H- [high] x -> fixed abc\n- [medium] y -> dismissed: spec\n")" 0

fx_done merge-pr-defer
