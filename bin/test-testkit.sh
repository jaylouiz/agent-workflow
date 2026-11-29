#!/usr/bin/env bash
# Tests for bin/testkit.sh, the shared fixture of the merge-pr suites (#107). Run: bash bin/test-testkit.sh
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# a machine whose own config names another default branch and turns background gc on: the fixture ignores both
U=$(mktemp -d); printf '[init]\n\tdefaultBranch = trunk\n[gc]\n\tauto = 1\n' >"$U/gitconfig"
export GIT_CONFIG_GLOBAL="$U/gitconfig" GH_REPO=me/mine WF_REPO=me/mine
# shellcheck source=testkit.sh
. "$DIR/testkit.sh"
rm -rf "$U"

eq "T is a physical directory" "$([ -d "$T" ] && [ "$T" = "$(cd "$T" && pwd -P)" ] && echo yes)" yes
eq "GH_REPO/WF_REPO from the caller unset" "${GH_REPO:-}:${WF_REPO:-}" ":"
eq "workflow state isolated in T" "$WF_GLOBAL_SETTINGS:$WF_ISSUE_LOG_DIR" "$T/no-global-settings.sh:$T/issue-logs"

git init -q "$T/r"; git init -q --bare "$T/o.git"; git clone -q "$T/o.git" "$T/c" 2>/dev/null
eq "git init lands on main despite the user's trunk" "$(git -C "$T/r" symbolic-ref --short HEAD)" main
eq "a bare origin's HEAD is main" "$(git -C "$T/o.git" symbolic-ref HEAD)" refs/heads/main
(cd "$T/c" && echo a >a && git add a && git commit -qm a && git push -q origin HEAD 2>/dev/null)
eq "a clone commits as the fixed identity on main" "$(git -C "$T/c" log -1 --format=%an:%ae):$(git -C "$T/c" branch --show-current)" "t:t@t:main"
eq "no background gc or maintenance" "$(git -C "$T/c" config gc.auto):$(git -C "$T/c" config maintenance.auto)" "0:false"

fx_gh_stub <<'EOF'
  "pr view 7"*) echo seven ;;
  "repo view --json nameWithOwner"*) echo own/override ;;
EOF
eq "gh: a suite arm answers" "$(gh pr view 7 --json x)" seven
eq "gh: a suite arm wins over a shared one" "$(gh repo view --json nameWithOwner --jq .nameWithOwner)" own/override
fx_gh_stub </dev/null
eq "gh: shared repo view (prep's repo lookup)" "$(gh repo view --json nameWithOwner --jq .nameWithOwner)" acme/widgets
eq "gh: shared repo view follows FX_GH_REPO" "$(FX_GH_REPO=a/b gh repo view --json nameWithOwner)" a/b
eq "gh: shared actions/runs lookup" "$(gh api 'repos/{owner}/{repo}/actions/runs?head_sha=abc')" '{"workflow_runs":[]}'
out=$(gh pr merge 9 2>&1); rc=$?
eq "gh: an unhandled call fails loudly" "$rc:$out" "1:gh stub: unhandled: pr merge 9"
eq "gh: every call logged with its GH_REPO" "$(GH_REPO=x/y gh repo view --json nameWithOwner >/dev/null; tail -1 "$T/gh.log")" "GH_REPO=x/y repo view --json nameWithOwner"

echo 'gh-work github.com' >"$T/ssh-hosts"
eq "ssh -G: a mapped alias" "$(ssh -G gh-work | awk '$1 == "hostname" {print $2}')" github.com
eq "ssh -G: an unmapped host is itself" "$(ssh -G example.org | awk '$1 == "hostname" {print $2}')" example.org
ssh git@github.com true 2>/dev/null; eq "ssh: never connects" "$?" 255

fx_done testkit
