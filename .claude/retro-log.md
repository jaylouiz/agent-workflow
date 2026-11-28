# Retro running log

Never loaded into a session. Format and rules: `skills/aw-retro/SKILL.md`.

## Context size (words)
| date | run | global/CLAUDE.md | issue-workflow.md | skills/*/SKILL.md | total | note |
|---|---|---|---|---|---|---|
| 2026-11-06 | run_869230114ca7 | 524 / 29 | 424 | 7629 | 8577 | baseline, profile added in #30 |
| 2026-11-06 | run_869230114ca7 (retro) | 524 / 29 | 434 | 7647 | 8605 | no context file changed after #32's merge; +28 is a measuring difference (baseline taken before the PR's last edits), no convergence pass |
| 2026-11-06 | run_2f339c0163f0 | 524 / 29 | 434 | 8026 | 8984 | +379 in SKILL.md: ~330 from 73acf37 (Issue standard, user commit), ~50 from #41/#33-34; no convergence pass on a fresh user change, next retro decides |
| 2026-11-28 | run_895c8ded04d4 | 876 / 5299 | 559 | 11553 | 12988 | +4004 vs 2026-11-06 (7 PRs incl. #39 subagent mode, #64, #40 statuses); no convergence pass, CLAUDE.md far under budget; start-context not measured |
| 2026-11-28 | run_29b9827d36fa | 876 / 5299 | 573 | 11570 | 13019 | wave 1, 8 PRs; +15 words from this retro; no convergence pass; start 53490 (tools 74.7k chars, skill listing 30k chars, instruction files 5.7k chars; no growth cause found) |

## Watch list
| id | root cause | kind | target | seen | last | status |
|---|---|---|---|---|---|---|
| W1 | no project config: merge-pr after left the live skills stale (main checkout 9 commits behind), prep ran no verify; 3 min | missing-instruction | .claude/issue-workflow.sh | 1 | run_c2462e5895bd | fixed 2026-11-06 .claude/issue-workflow.sh (#30): confirmed at PR #35, prep ran wf_verify and `after` left main at origin/main |
| W2 | inbox finding (#18) gave a repro that passed (spaced cwd instead of spaced skill dir); 2 min | spec-gap | inbox issue template (global CLAUDE.md) | 1 | run_c2462e5895bd | watching |
| W3 | guard.sh python block in shell single quotes broke on apostrophes; 6 min | escaped | guard.sh | 1 | run_869230114ca7 (4 guard.sh fix commits, no recurrence) | fixed 2026-11-06 guard.sh:73: expect no quote-breakage in the python block (chr(39) note, PR #26) |
| W4 | lead self-review of a risk-area PR misses mediums the opus reviewer then finds (#29: 2; #36: 1 ANSI-C false positive; #41: 3 in the busy-worker check); each cost one fix + delta round (~10 min) | escaped | aw-build / WF_RISK_GLOBS | 3 | run_2f339c0163f0 | fixed 2026-11-06 .claude/issue-workflow.sh WF_RISK_GLOBS (#30 D2): working, all caught before merge; if it keeps costing a round, have the lead run /code-review high on risk-area PRs |
| W5 | checks grow with the suite: wf_verify 24 s -> 1m32 s once test-sweep.sh landed (#41), run 3-4x per PR; sweep.sh reads every Run and worker (49 Runs, 913 rows, ~19 s wall) on each `after` | overkill | wf_verify / sweep.sh | 1 | run_2f339c0163f0 | watching |
| W6 | workers' own E2E runs compete with a running merge gate (5 gate timeouts in the previous run); kan-do #832 added a one-gate-per-machine lock and resumable retries, no timeouts after it in run_fd26a18cf203; worker-side throttle (next.sh holding E2E stages, or workers taking the gate lock) not built | overkill | next.sh / spec.sh / task-template.md | 2 | run_fd26a18cf203 | watching: build the throttle only if a gate times out again |
| W7 | Playwright 1.59 toHaveScreenshot `style` option leaves the pinned-clock app bar painted and `--update-snapshots` (changed) keeps the old PNG; 10 min; plus stale echo covered the card in a pickUp after Escape (5 min, #834) | tool-failure | kan-do tests/e2e | 1 | run_fd26a18cf203 | watching |
| W8 | another session's review (non-Orca Claude session, ended) not findable via orca/ListAgents; found by transcript grep in ~/.claude/projects/<repo>; 5 min | rediscovery | session-handoff (no target; epic #29 reshapes the skills) | 1 | session main-82d03bf9 | watching: act only if it recurs |

| W9 | spec for a state-owning script (rounds.sh, #39 subagent round state) listed read-side transitions, not write-command misuse; fix rounds each added a new edge (40 min + 10 min, 2 runs of PRs) | spec-gap | aw-specify | 2 | run_895c8ded04d4 | fixed 2026-11-28 skills/aw-specify/SKILL.md step 2 (draft body): expect fewer fix rounds on state-script PRs |
| W10 | decide.sh request reports one decision-format violation per call (4 tries, 4 min) | back-and-forth | bin/decision_format.py | 1 | run_895c8ded04d4 | watching: collect all violations if it recurs |
| W11 | new git-fixture tests: default branch name and background repack race passed locally, failed on CI (8 + 10 min) | escaped | test fixtures | 2 | run_895c8ded04d4 | watching: add a shared fixture helper if a third appears |
| W12 | leads reported route=lead where merge-pr prep routes reviewer (>400 lines); every reviewer-route PR had medium+ findings | escaped | aw-build route report | 1 | run_895c8ded04d4 | watching |
| W13 | review-section writers (worker replace on a substring matched inside a backtick span wiped PR #77's body; a review worker reported done without the section landing in PR #68); 7 min | escaped | skills/aw-coordinate/task-template.md reviewer step | 1 | run_29b9827d36fa | fixed 2026-11-28 task-template.md reviewer step: expect line-leading replace plus a body self-check, no lost PR bodies |
| W14 | full test.sh (4-6 min) run in the foreground hits the 2 min limit and shows its tail only at the end; 6 min | wait | .claude/issue-workflow.md gate command | 1 | run_29b9827d36fa | fixed 2026-11-28 .claude/issue-workflow.md: expect workers start it with run_in_background |
| W15 | lead's 2-round cap meets regressions each fix commit introduced (3rd unofficial round, 15 min); the coordinator added an independent reviewer on a lead-route merge-gate PR and it found a medium the lead missed | rule-overload | task-template.md lead route | 1 | run_29b9827d36fa | watching |
| W16 | CHANGELOG Unreleased conflicts between parallel PRs (3 conflict-only fix workers); filed as #75 | missing-instruction | docs/releasing.md | 1 | run_29b9827d36fa | watching: inbox #75 |
| W17 | settings come only from config files (WF_NO_WAIT_CI env ignored, 3 min); lead told to wait on a CONFLICTING PR (10 min) | rediscovery | tests / wave brief | 1 | run_29b9827d36fa | watching |
