# Dev Rules

## Critical Dev Rules

### NEVER run entire large jobs locally

For jobs with many models (e.g., `daily_ez_metrics_job` with 3000+ models), grep the stdout file for `ERROR|FAIL` lines to identify specific failing models. Investigate and fix only those.

## Feedback Handling

When an engineer replies with feedback on your fix, use `/user-feedback fix-data-alerts` to process it. The user-feedback skill will:
1. Parse the feedback and categorize it
2. Correct the fix if needed (pushes to the existing PR branch)
3. Update `solution-principles.md` and/or `SKILL.md` with new patterns
4. Commit skill file updates to the same PR

## Phase 4 Failure Handling

If PR creation fails during Phase 4:

- **Push rejected** (e.g., branch already exists): try a different branch name with a numeric suffix (`-2`, `-3`). If still failing, leave changes committed locally and report the branch name in the summary so an engineer can push manually.
- **`gh` CLI unavailable or unauthenticated**: fall back to `$GITHUB_TOKEN` + `curl`. If neither path works, push the branch (if possible) and report the branch name in the summary — the engineer can run `gh pr create` themselves.
- **GitHub API error after push succeeded** (e.g., token expired, rate limit): the branch is already pushed. Report the branch name in the summary so the engineer can open the PR manually.
- **No auth at all and `git push` fails**: changes are committed locally but cannot be pushed. Report this clearly in the summary.

In all failure cases, **still write the fix_summary.md** with all diagnostic info. The investigation and fix are not wasted — only the PR automation failed.
