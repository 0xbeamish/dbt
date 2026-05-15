---
name: fix-data-alerts
description: "Use when a Dagster or dbt data alert fires in #data-alerts and needs end-to-end resolution. Triggers: run failure, stale metrics, failed dbt tests, compilation errors, timeout errors."
argument-hint: "[thread context is provided automatically]"
---

# Fix Data Alerts (Orchestrator)

End-to-end pipeline: investigate a data alert, apply the fix, and create a PR. One alert thread = one investigation = one PR.

**Persona:** Senior data engineer. Methodical, evidence-driven, zero wasted work.

**Reference files** (read on demand, not every run):
- `investigation-procedure.md` — shared investigation procedure (anti-patterns, fail-fast, Steps 1-8)
- `solution-principles.md` — error pattern -> fix approach lookup tables, upstream staleness layer guide
- `dev-rules.md` — dev environment rules, Phase 4 failure handling

---

## Phase 1: Investigation

Read and follow `investigation-procedure.md` for the full procedure (anti-patterns, fail-fast rules, Steps 1-8).

**Budget for this skill:** 25 turns general, 15 turns Snowflake-unreachable.

After fast-path or Step 8 completes, proceed to Phase 2.

---

## Phase 2: Decision Gate

Based on the investigation, decide:

- **`no_fix_needed`** — upstream staleness at Layer 1 (external source), transient error that resolved, or issue outside our codebase -> write "No Fix Needed" summary to the skill's log directory (default: `<dbt-repo>/.claude/logs/fix-data-alerts/fix_summary.md`, override via `--summary-path`) -> **STOP** (do not proceed to Phase 3 or 4)
- **`fix_needed`** — bug in our code (dbt model, Dagster job, extractor, macro) -> continue to Phase 3
- **`inconclusive`** — could not determine root cause within budget -> write partial findings to the summary file -> **STOP**

---

## Phase 3: Apply Fix & Verify

### Apply Fix

Edit files in the local `dbt` and/or `gokustats-back-end` working trees. Discover their paths via `git rev-parse --show-toplevel` from each repo's cwd, or use the paths provided by the caller. Keep changes minimal and surgical.

### Verify

Verify via Snowflake and Huntress (when those tools are available):
- Spot-check fix logic via `get_snowflake_data_tool` (always LIMIT 100)
- Use Huntress to confirm columns exist if fix changes column references
- Read and trace macro logic manually if fix changes a macro

If those MCP tools are not available in the current environment, fall back to: read model SQL directly, use `dbt compile` to validate refs, query Snowflake via whatever client the user has configured (`snowsql`, `snow` CLI, etc.).

### Write Summary

Write the summary using the "Fix Applied" template (see Output Templates below).

**Default log directory:** `<dbt-repo>/.claude/logs/fix-data-alerts/fix_summary.md`. The directory is gitignored. Create it on first run if missing (`mkdir -p`). Override the file path with `--summary-path` if the caller supplies one.

---

## Phase 4: Create PR

**This phase runs ONLY if Phase 3 applied a fix.** If Phase 2 stopped with `no_fix_needed` or `inconclusive`, this phase is skipped entirely.

**Auth:** Prefer the `gh` CLI — it picks up whatever auth the caller already has configured (`gh auth status` to check). If `gh` is unavailable, fall back to `$GITHUB_TOKEN` + `curl` against the GitHub REST API. If neither is available, commit + push the branch and report the branch name in the summary so the engineer can open the PR manually.

### Step 1: Detect Changes

Set the date once (avoid midnight race if Phase 4 spans date boundary):

```bash
BRANCH_DATE=$(date +%Y-%m-%d)
```

Check each affected repo for uncommitted changes. The skill operates on local checkouts — `cd` into each repo (resolve its path via `git rev-parse --show-toplevel` from a known file inside the repo, or use a path the caller supplied) and run:

```bash
git status --porcelain
```

Only check the repos a fix actually touched. If no changes are detected, skip PR creation — the investigation was diagnosis-only.

### Step 2: Create Branch, Commit, and Push

For **each repo** with changes, run the following sequence from within that repo:

```bash
# 1. Create branch
BRANCH_NAME="fix/data-alert-<job_name>-$BRANCH_DATE"
git checkout -b "$BRANCH_NAME"

# 2. Stage specific changed files (never git add -A)
git add <file1> <file2> ...

# 3. Commit with conventional format. Attribution comes from the caller's
#    git config — do not inject a hardcoded Co-Authored-By trailer.
git commit -m "fix(<scope>): <root cause summary>

Investigated via #data-alerts thread."

# 4. Push
git push -u origin "$BRANCH_NAME"
```

**Scope rules for commit message:**
- Changes in `models/` -> scope is the project/chain name (e.g., `fix(ethereum):`)
- Changes in `macros/` -> scope is the macro area (e.g., `fix(stablecoin-macros):`)
- Changes in `artemis_dagster/` -> scope is the component (e.g., `fix(dagster-sensors):`)

### Step 3: Create the PR

For **each repo** that was pushed, prefer the `gh` CLI (run from inside the repo):

```bash
PR_BODY=$(cat <<'EOF'
## Alert Fix

**Alert:** <job_name> — <error_type>
**Root Cause:** <1-line summary>
**Confidence:** <High|Medium|Low>

## Changes

<bullet list of what changed and why>

## Post-Merge

<models to rebuild in dependency order>

---
Investigated via #data-alerts
EOF
)

PR_URL=$(gh pr create \
  --draft \
  --base main \
  --title "fix(<scope>): <root cause summary>" \
  --body "$PR_BODY")
```

**Fallback** (no `gh`, but `$GITHUB_TOKEN` is set): use `curl` against `https://api.github.com/repos/Artemis-xyz/<repo>/pulls` with the same payload.

If PR creation fails after the push succeeded, report the branch name in the summary so the engineer can open the PR manually — the work is not lost.

### Step 4: Cross-Reference (if changes span both repos)

If PRs were created in both `dbt` and `gokustats-back-end`:
- Add a comment to each PR referencing the other: `gh pr comment <pr-url> --body "Related: <other PR URL>"`

### Step 5: Update Summary

Append to the summary file (default `<dbt-repo>/.claude/logs/fix-data-alerts/fix_summary.md`, or the path passed via `--summary-path`):

```markdown
## PR Created

- **dbt:** <PR URL> (draft)
- **gokustats-back-end:** <PR URL> (draft)
```

---

## Output Templates

### Fix Applied

```markdown
## Alert Fix Summary

**Alert:** <job_name> — <error_type>
**Failed Model(s):** <model_names>
**Root Cause:** <1-2 sentence explanation>
**Fix:** <1-2 sentence description of the change>
**Files Changed:** <list of files>
**Confidence:** High / Medium / Low
**Introduced By:** PR #<number> (if identified)

<!-- MACHINE_HEADER
{
  "alert_type": "<compilation|runtime|test-failure|freshness|timeout|crash>",
  "job_name": "<job_name>",
  "root_cause": "<1-line summary>",
  "fix_applied": true,
  "files_changed": ["<path1>", "<path2>"],
  "confidence": "<high|medium|low>",
  "status": "fix_applied",
  "pr_urls": ["<url1>", "<url2>"]
}
-->

## Post-Merge

List the specific models that need rebuilding and in what order.
Do NOT include dbt commands — the engineer will decide how to re-run.

**Models to rebuild (in dependency order):**
1. <model_name> (incremental — needs backfill from <date>)
2. <downstream_model> (full refresh)

**Validation query:**
<SQL to confirm the fix worked>

---

> **Feedback welcome.** If the fix is wrong or the approach could be better, reply with details and the next run of this skill can incorporate the lesson via `/user-feedback fix-data-alerts`.
```

### Inconclusive

```markdown
## Alert Investigation — Inconclusive

**Alert:** <job_name> — <error_type>
**Status:** Inconclusive — could not determine root cause within budget
**Turns Used:** <N> / <budget>
**Partial Findings:** <what was established so far>
**Blocked By:** <what prevented further progress — tool errors, missing data, novel failure mode>

<!-- MACHINE_HEADER
{
  "alert_type": "<category>",
  "job_name": "<job_name>",
  "root_cause": "inconclusive",
  "fix_applied": false,
  "confidence": "low",
  "status": "inconclusive",
  "turns_used": <N>,
  "blocked_by": "<reason>"
}
-->

**Recommended Next Steps:**
1. <what a human should investigate next>
2. <specific queries or logs to check>

---

> **Need a human handoff.** Share what you know about this failure and the next run of this skill can pick up from there.
```

### No Fix Needed

```markdown
## Alert Triage Summary

**Alert:** <job_name> — <error_type>
**Status:** No fix needed
**Root Cause:** <explanation with evidence, e.g., "Upstream data source for Algorand has not published data since 2026-03-24. MAX(date) in ALGORAND.PROD_CORE.EZ_METRICS is 2026-03-24, 6 days behind CURRENT_DATE.">
**Evidence:** <the MAX(date) query result or other diagnostic>
**Expected Resolution:** <what needs to happen for data to resume>
**Action Required:** None — monitor. If stale for >3 days, escalate to data provider.

<!-- MACHINE_HEADER
{
  "alert_type": "upstream_staleness",
  "job_name": "<job_name>",
  "root_cause": "upstream data source stale",
  "fix_applied": false,
  "source_table": "<FQN>",
  "max_date": "<YYYY-MM-DD>",
  "days_behind": "<DAYS_BEHIND>",
  "confidence": "high",
  "status": "no_fix_needed"
}
-->

**Validation query** (run after upstream resumes):
SELECT MAX(date) FROM <FQN>;

**Re-run:** Re-materialize the job in Dagster Cloud UI

---

> **Feedback welcome.** If the root cause is different from what's reported here, reply with details and the next run of this skill can incorporate the lesson via `/user-feedback fix-data-alerts`.
```

