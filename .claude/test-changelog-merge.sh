#!/usr/bin/env bash
# Parallel PRs each add a line under `## [Unreleased]`: this repo's .gitattributes must let them merge without a
# conflict, both lines kept once (#75). Run: bash .claude/test-changelog-merge.sh
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; n=0
eq() { n=$((n + 1)); [ "$2" = "$3" ] || { fail=$((fail + 1)); echo "FAIL [$1] want '$3' got '$2'"; }; }
q() { git -c user.email=t@t -c user.name=t -c init.defaultBranch=main "$@"; }

eq "CHANGELOG.md merges by union here" "$(git -C "$ROOT" check-attr merge CHANGELOG.md | sed 's/.*: //')" union

add() { # add <line>: a new line at the top of `### Fixed` under Unreleased
  LINE=$1 perl -0pi -e 's/(## \[Unreleased\]\n\n### Fixed\n\n)/$1- $ENV{LINE}\n/' CHANGELOG.md
}
cd "$T" && q init -q && cp "$ROOT/.gitattributes" . &&
  printf '# Changelog\n\n## [Unreleased]\n\n### Fixed\n\n- older fix\n\n## [1.0.0] - 2026-01-01\n' >CHANGELOG.md &&
  q add -A && q commit -qm init || exit 1
for dir in a-into-b b-into-a; do
  q checkout -q main && q checkout -q -b "a-$dir" && add "PR A fix" && q commit -qam a
  q checkout -q main && q checkout -q -b "b-$dir" && add "PR B fix" && q commit -qam b
  if [ $dir = a-into-b ]; then q checkout -q main && q merge -q "a-$dir" && q checkout -q "b-$dir"; else q checkout -q main && q merge -q "b-$dir" && q checkout -q "a-$dir"; fi
  q merge -q --no-edit main >/dev/null 2>&1; rc=$?
  eq "$dir: no conflict" "$rc:$(q diff --name-only --diff-filter=U)" "0:"
  eq "$dir: both lines, once each" "$(grep -c '^- PR A fix$' CHANGELOG.md):$(grep -c '^- PR B fix$' CHANGELOG.md):$(grep -c '^- older fix$' CHANGELOG.md)" "1:1:1"
  eq "$dir: no conflict markers" "$(grep -cE '^(<<<<<<<|=======|>>>>>>>)' CHANGELOG.md)" 0
  q reset -q --hard && q checkout -q main && q reset -q --hard "$(q rev-list --max-parents=0 HEAD)"
done

echo "changelog-merge: $((n - fail))/$n passed"
[ $fail = 0 ]
