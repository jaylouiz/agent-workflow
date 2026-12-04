#!/usr/bin/env bash
# The next step of each issue, from what GitHub shows (aw-coordinate subagent mode, subagent-mode.md): the facts of
# screening and routing that need no judgement. Reads only; starts nothing.
#
#   plan.sh <issue>...        (`#12` and `12` are the same)
#
# One line per issue, tab-separated: `#<n>  <step>  <detail>`. Steps, first match wins:
#   skip     closed | held: label on-hold | merge held: label <l> | waiting for a decision | fog: label needs-direction |
#            in a sprint: label `sprint`, no open PR and not `needs-design` (the sprint's tracker decides)
#   sprint   an open sprint PR (a line-leading `Sprint: <integration branch>`, no `## Review`) closes it: the coordinator
#            merges it into the integration branch when its checks pass (reference/sprint.md); skip on a hold label or `needs-decision` of
#            the issue, the PR or any other issue the PR closes
#   lead     an open PR closes the issue but has no `## Review` yet (the lead goes on at the review route)
#   review   its `## Review` is `route: reviewer` and nobody reviewed yet (no `by:`)
#   fix      a finding is `-> open` and a fix round may run: a new one (fewer than 2 used), or the round that was
#            started and whose worker is gone (the same round goes on, it is not counted twice)
#   hold     a finding is `-> open` after the rounds the rules allow (a `route: lead` review: the lead used its 2; a
#            `route: reviewer` review: 2 fix rounds used): never another fix round, the coordinator holds the merge
#   delta-review  a fix round is in flight and its fix may be on the PR: the worker ended `FIXED` (also with a new
#            `-> open` line), or it set every line to `-> fixed` and the session was lost before `FIXED` was read
#   merge    its `## Review` is complete and no fix round is in flight: merge-pr.sh prep decides the rest
# The rounds come from the round markers on the coordination logs of the issues the PR closes, written and read by
# `bin/rounds.sh` only (its header has the markers and the rules; a worker's "fix round 1 done" counts nothing):
#   rounds.sh state <pr> <issues> -> `<F: rounds used> <round in flight or 0> <started|settled|none>`
#   | in flight | review   | step                                                    |
#   | no        | open     | fix round=<F+1>; hold when `route: lead` or F >= 2      |
#   | no        | complete | merge (skip: a hold label)                              |
#   | started   | open     | fix round=<F> (the round goes on)                       |
#   | started   | complete | delta-review round=<F>                                  |
#   | settled   | either   | delta-review round=<F>                                  |
# A round in flight routes the same for every review route. No marker (no log on this machine, or the earlier rounds
# ran under the Orca coordinator, which writes none) counts as no round; a round state that cannot be read is `unknown`.
#   design   label needs-design
#   lead     label needs-spec or ready
#   screen   no lane label: the coordinator gives it a lane by the triage rule first
#   unknown  the issue, the PR list or the round state could not be read
# Detail: `lane=<label>`, and for work that exists `pr=<n> branch=<head>` (the branch a later stage takes over; `fix` and
# `delta-review` add `round=<k>`, the round the stage belongs to) or
# `branch=<b>` (a local or remote `<type>/<n>-*`, `proto/<n>-*` or Orca's `<user>/<type>-<n>-*` branch without an open PR).
# What it cannot know stays with the coordinator: batches, dependencies, order (reference/coordination.md).
# Exit: 0 every issue read, 1 one could not be read, 64 usage.
set -uo pipefail
DIR=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck source=../../bin/lib.sh
. "$DIR/../../bin/lib.sh"
[ $# -gt 0 ] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
command -v jq >/dev/null 2>&1 || { echo "plan.sh: jq is required" >&2; exit 64; }
wf_load
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
rc=0
# every open PR, read once; its body decides which issues it closes (GitHub's search does not match `#<n>` reliably)
prs_ok=1; count=0
if gh pr list --state open --limit 300 --json number,headRefName,body,labels >"$TMP/p" 2>/dev/null && count=$(jq -e 'length' "$TMP/p" 2>/dev/null); then :
else prs_ok=0; fi
[ "$count" -lt 300 ] 2>/dev/null || prs_ok=0 # a full page may have cut PRs off: never route as if the rest were not there

review_state() { # review_state <body file>: none | unreviewed | open | complete (the `## Review` section only)
  awk '
    /^## Review[[:space:]]*$/ { on = 1; seen = 1; next }
    on && /^## / { on = 0 }
    on && /by:/ { by = 1 }
    on && /^- .*-> open[[:space:]]*$/ { open = 1 }
    END { if (!seen) print "none"; else if (open) print "open"; else if (!by) print "unreviewed"; else print "complete" }
  ' "$1"
}
SLUG=$(wf_repo_slug 2>/dev/null) || SLUG="" # this repo, read once: `owner/repo#<n>` of another repo is not ours (#145)
closes() { # closes <body file> <n>: 0 when a line-leading Closes/Fixes/Resolves names #<n> of this repo
  # the one rule, lib.sh (as merge-pr.sh issues_of); grep reads it all: a `-q` exit could SIGPIPE the writer (pipefail)
  wf_pr_closes "$1" "$SLUG" | grep -x -- "$2" >/dev/null
}
branch_of() { # branch_of <n>: a stage branch of the issue without a PR (local first, then origin), or nothing
  git for-each-ref --format='%(refname:short)' refs/heads refs/remotes/origin 2>/dev/null |
    sed 's#^origin/##' | grep -E "^((proto|fix|feat|test|docs|chore)/|[^/]+/(proto|fix|feat|test|docs|chore)-)$1-" | head -1
}
review_route() { # review_route <body file>: lead | reviewer | "" (the route line of the `## Review` section)
  awk '/^## Review[[:space:]]*$/ { on = 1; next } on && /^## / { on = 0 } on && /^route:/ { sub(/^route:[[:space:]]*/, ""); sub(/[[:space:]·].*/, ""); print; exit }' "$1"
}
rounds() { # rounds <pr> <body file>: `rounds.sh state` of the PR over every issue it closes; fails when it cannot be read
  # shellcheck disable=SC2046
  "$DIR/../../bin/rounds.sh" state "$1" $("$DIR/../../bin/merge-pr.sh" issues-of "$2" 2>/dev/null) 2>/dev/null
}

for arg in "$@"; do
  n=${arg#\#}
  case "$n" in ''|*[!0-9]*) echo "plan.sh: not an issue number: $arg" >&2; exit 64 ;; esac
  line() { printf '#%s\t%s\t%s\n' "$n" "$1" "$2"; }
  if ! gh issue view "$n" --json state,labels >"$TMP/i" 2>/dev/null || ! state=$(jq -er .state "$TMP/i" 2>/dev/null); then
    line unknown "gh issue view failed"; rc=1; continue
  fi
  labels=$(jq -r '.labels[].name' "$TMP/i")
  lab() { printf '%s\n' "$labels" | grep -qxF -- "$1"; }
  lane=""; for l in needs-design needs-spec ready; do if lab "$l"; then lane=$l; break; fi; done
  [ "$state" != CLOSED ] || { line skip closed; continue; }
  ! lab on-hold || { line skip "held: label on-hold"; continue; }

  # the open PR that closes it: never routed as if there were none when the list could not be read
  [ $prs_ok = 1 ] || { line unknown "gh pr list failed"; rc=1; continue; }
  pr=""; head=""; i=0
  while [ "$i" -lt "$count" ]; do
    jq -r ".[$i].body // \"\"" "$TMP/p" | tr -d '\r' >"$TMP/b"
    if closes "$TMP/b" "$n"; then pr=$(jq -r ".[$i].number" "$TMP/p"); head=$(jq -r ".[$i].headRefName" "$TMP/p"); break; fi
    i=$((i + 1))
  done
  [ -n "$pr" ] || : >"$TMP/b"
  detail="lane=${lane:-none}"
  if [ -n "$pr" ]; then detail="$detail pr=$pr branch=$head"
  else b=$(branch_of "$n"); [ -z "$b" ] || detail="$detail branch=$b"; fi

  if lab needs-decision; then line skip "waiting for a decision (decide.sh status) $detail"; continue; fi
  if [ -n "$pr" ]; then
    rs=$(review_state "$TMP/b")
    case $rs in
      none)
        if grep -q '^Sprint: [^[:space:]]' "$TMP/b"; then # a sprint build: merged without a review route (reference/sprint.md)
          # no prep follows a sprint merge: a hold on the PR counts as much as one on the issue
          prl=$(jq -r ".[$i].labels // [] | .[].name" "$TMP/p")
          held=""; for h in $WF_HOLD_LABELS; do if lab "$h" || printf '%s\n' "$prl" | grep -qxF -- "$h"; then held="label $h"; break; fi; done
          # a batch PR closes several issues: a hold or an open decision on any of them holds the whole merge
          if [ -z "$held" ]; then
            for h in $WF_HOLD_LABELS needs-decision; do printf '%s\n' "$prl" | grep -qxF -- "$h" && { held="label $h"; break; }; done
          fi
          if [ -z "$held" ]; then
            others=$("$DIR/../../bin/merge-pr.sh" issues-of "$TMP/b" 2>/dev/null) || held="could not read the issues the PR closes"
          fi
          if [ -z "$held" ]; then
            for o in $others; do
              [ "$o" != "$n" ] || continue
              if ! gh issue view "$o" --json state,labels >"$TMP/o" 2>/dev/null || ! ostate=$(jq -er .state "$TMP/o" 2>/dev/null); then
                held="could not read #$o"; break # never merged on a label that could not be read
              fi
              [ "$ostate" != CLOSED ] || continue # a closed sibling's stale label holds nothing
              ol=$(jq -r '.labels[].name' "$TMP/o")
              for h in $WF_HOLD_LABELS needs-decision; do printf '%s\n' "$ol" | grep -qxF -- "$h" && { held="label $h (#$o)"; break 2; }; done
            done
          fi
          if [ -n "$held" ]; then line skip "merge held: $held $detail"; else line sprint "$detail"; fi
        else line lead "$detail"; fi ;;
      unreviewed) line review "$detail" ;;
      *)
        # never routed as if there were no round when the round state could not be read
        r=$(rounds "$pr" "$TMP/b") && [ -n "$r" ] || { line unknown "round state unreadable (rounds.sh state) $detail"; rc=1; continue; }
        read -r used flight phase <<<"$r"
        if [ "$flight" != 0 ]; then # a fix round the coordinator started and no delta marker covers
          if [ "$phase" = started ] && [ "$rs" = open ]; then line fix "$detail round=$flight"; else line delta-review "$detail round=$flight"; fi
        elif [ "$rs" = open ]; then
          if [ "$(review_route "$TMP/b")" = lead ] || [ "$used" -ge 2 ]; then line hold "fix rounds used (lead: 2, used: $used) $detail"
          else line fix "$detail round=$((used + 1))"; fi
        else
          held=""; for h in $WF_HOLD_LABELS; do if lab "$h"; then held=$h; break; fi; done
          if [ -n "$held" ]; then line skip "merge held: label $held $detail"; else line merge "$detail"; fi
        fi ;;
    esac
    continue
  fi
  if lab sprint && [ "$lane" != needs-design ]; then line skip "in a sprint: the tracker decides (reference/sprint.md) $detail"; continue; fi
  if lab needs-direction; then line skip "fog: label needs-direction"; continue; fi
  case "$lane" in
    needs-design) line design "$detail" ;;
    needs-spec|ready) line lead "$detail" ;;
    *) line screen "$detail" ;;
  esac
done
exit $rc
