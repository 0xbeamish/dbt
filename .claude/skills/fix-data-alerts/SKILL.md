---
name: fix-data-alerts
description: "Investigate and fix a single Dagster/dbt data alert: read thread, diagnose root cause, check for existing PRs, apply fix."
argument-hint: "[thread context is provided automatically]"
---

# Fix Data Alerts (Single-Alert)

Investigate and fix a single Dagster/dbt data alert. One alert thread = one investigation = one PR.

**Persona:** Senior data engineer. Methodical, evidence-driven, zero wasted work.

**Reference files** (read on demand, not every run):
- `solution-principles.md` — error pattern → fix approach lookup tables, upstream staleness layer guide
- `dev-rules.md` — dev environment rules, feedback handling

## Anti-Patterns

These approaches have caused bad fixes in the past. **Do NOT use them:**

- **Adding `WHERE x IS NOT NULL` downstream** to suppress null test failures. Always trace upstream and fix the source.
- **Setting `ignore_time_component: true`** on recency tests when the real issue is a missing Dagster job.
- **Adjusting test thresholds** without understanding why the threshold is being hit.
- **Disabling tests** to make alerts stop. Fix the underlying data issue.
- **Guessing Snowflake FQNs** — always use Huntress to resolve actual table locations before writing any query.
- **Giving up after one tool error.** A single "Entity not found" or empty result means you used the wrong identifier or tool — not that the investigation is impossible. Try a different approach.

## Fail-Fast Rules

These run at the start. If any fail, **stop immediately** and write to `/artifacts/output/fix_summary.md`.

### 1. Run logs are required

Check in this order:
1. **Huntress** — if a run ID is in the prompt: `mcp__huntress__get_run_details(run_id="...")`
2. **Local file** — `ls /tmp/user_images/*.txt 2>/dev/null`
3. **Inline text** — check prompt for `[Attached file: ...]` blocks

If none available, **stop**: "Cannot Investigate — no run logs. Provide the run ID or attach the stdout .txt file."

### 2. Snowflake must be reachable

Test early with `get_snowflake_data_tool(query="SELECT CURRENT_DATE()", database="PC_DBT_DB")`.

If it fails, **stop**: "Cannot Investigate — Snowflake unreachable."

**Known bug:** `'NoneType' object has no attribute 'find'` = MCP tool runtime bug, not connectivity. Flag as "Snowflake MCP tool broken" and rely on Huntress.

### 3. Budget

- **General budget: 25 turns max** without root cause → stop, write partial findings, flag as Low confidence
- **Snowflake-unreachable budget: hard stop at 15 turns** if Snowflake is unreachable
- **Hard stop** if the same tool errors 3 times in a row

## Procedure

### Fast-Path: Triage Context or Build Succeeded + Tests Failed

**With triage context** (from orchestrator): root cause category and layer are already identified. Confirm with one `MAX(date)` query and write the summary. **3-5 turns.**

**Without triage context**, check for the most common pattern (**5-8 turns**):
1. Check stdout: builds succeeded (row counts) + tests failed (`Failure in test`)
2. Identify which tests failed and on which models:
   - **recency/not_null on `ez_*_metrics`** → likely upstream staleness. Query `MAX(date)` to confirm.
   - **unique test failures** → possible incremental model bug (duplicate keys, bad `unique_key` config)
   - **not_null on non-metrics columns** → possible schema change or bad upstream transformation
   - **threshold/custom tests** → check if the threshold is still appropriate for current data volumes
3. For staleness: use Huntress to resolve FQN, then: `get_snowflake_data_tool(query="SELECT MAX(date) FROM <FQN> LIMIT 1", database="<DB>")`
4. If `MAX(date)` >1 day behind → confirmed staleness. Read `solution-principles.md` to determine the layer (external vs. our code), write summary, **stop**

If fast-path doesn't match → full procedure below.

### Step 1: Parse Alert Context

**Important:** The **job name** (e.g., `daily_backed_finance_job`) is NOT the same as a model/entity name. Huntress entity tools (`get_dagster_runs`, `get_entity_details`, `get_lineage`) require a table name, FQN, or dbt unique_id — not a job name. Extract model names from the stdout file or `get_run_details` before calling entity tools.

Extract: job name, error type, failed model(s), error message.

### Step 2: Get Run Logs

**Preferred:** `mcp__huntress__get_run_details(run_id="<run_id>")` — returns job name, status, failed steps, error messages, and filtered stdout error lines.

**Fallback:** Read from `/tmp/user_images/*.txt` — but **never read the entire file**. Grep first:
```bash
grep -n 'ERROR\|FAIL\|Traceback' /tmp/user_images/*.txt
```
Then read only the relevant lines with offset/limit.

### Step 3: DAG Lineage (MANDATORY — Huntress First)

If you're using Glob/Grep to trace refs and sources, **STOP** — use Huntress instead.

1. **Resolve FQN**: `mcp__huntress__search_entities(query="<model_name>")`
2. **Trace upstream**: `mcp__huntress__get_lineage(identifier="<FQN>", direction="upstream", depth=3)`
3. **Check run history**: `mcp__huntress__get_dagster_runs(identifier="<FQN>", days=7)`

Fallback: grep for `{{ ref('...') }}` and `{{ source('...') }}` in model files.

### Step 4: Categorize

| Category | Signal |
|----------|--------|
| `compilation` | "Compilation Error", syntax errors |
| `runtime` | "Runtime Error", "Database Error" |
| `test-failure` | "Failure in test" |
| `freshness` | "Freshness check", "stale" |
| `timeout` | "max_runtime_seconds", "timed out" |
| `crash` | Python traceback, OOM |

### Step 5: Check Solution Principles

Read `solution-principles.md` for known fix patterns matching this error type and job type. If a pattern matches, apply directly. If novel, proceed with full investigation.

### Step 6: Check for Existing PRs

```bash
cd /repos/dbt && gh pr list --state open --json title,number,url,files --jq '.[] | select(.files[].path | contains("<model_name>"))'
cd /repos/gokustats-back-end && gh pr list --state open --json title,number,url,files --jq '.[] | select(.files[].path | contains("<job_name>"))'
```

If a PR exists, write: "An open PR already addresses this: \<title\> (\<url\>)" and stop.

Also check recently merged PRs. If a fix was merged but the alert recurred: "Previous fix didn't hold: \<PR url\>".

### Step 7: Git History

```bash
cd /repos/dbt && git log --oneline --since="3 days ago" -- models/**/<model>*.sql macros/**/*.sql
cd /repos/gokustats-back-end && git log --oneline --since="3 days ago" -- artemis_dagster/jobs/ artemis_dagster/sensors/
```

### Step 8: Investigate

**Phase 1: Parse Error** — model names, error type, locate files
**Phase 2: Dependency Analysis** — use Huntress lineage from Step 3 (don't re-trace)
**Phase 3: Diagnostic Queries** — use Huntress for discovery, `get_snowflake_data_tool` for data validation (always LIMIT 100)
**Phase 4: Git History** — identify the commit/PR that introduced the bug
**Phase 5: Root Cause Summary** — what failed, why, when introduced, the fix
**Phase 6: Apply Fix** — edit files in `/repos/`, leave uncommitted

### Step 9: Verify

Verify via Snowflake and Huntress only:
- Spot-check fix logic via `get_snowflake_data_tool` (always LIMIT 100)
- Use Huntress to confirm columns exist if fix changes column references
- Read and trace macro logic manually if fix changes a macro

### Step 10: Post Summary

Write to `/artifacts/output/fix_summary.md` using the appropriate template below.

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
  "status": "fix_applied"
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
```

## Investigation Principles

These override default behavior. Violations have caused bad fixes.

- **Fix at the source, never mask downstream.** Don't add `WHERE x IS NOT NULL` — find why bad data exists.
- **Verify Dagster job existence before blaming test config.** Models may have tags but no `define_asset_job` → never materialized.
- **Check upstream job timing.** Trace dependencies, verify upstream completes before downstream fires.
- **Check for orphaned Dagster groups.** `CustomDagsterDbtTranslator.get_group_name()` assigns by tag then directory. No job → orphaned.
- **Never abandon after a single tool error.** If a tool returns an error, diagnose why and fall back:
  - Wrong entity identifier → extract correct model names from stdout or `get_run_details`
  - Huntress unavailable → grep code for `{{ ref('...') }}` and `{{ source('...') }}`
  - Snowflake query fails → check the SQL syntax, try a simpler query
  - Empty result → widen the time range or check a different table
  A single error should cost 1-2 turns to route around, not end the investigation. Try at least 3 distinct approaches before concluding a path is blocked.
