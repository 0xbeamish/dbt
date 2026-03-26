---
name: fix-data-alerts
description: "Investigate and fix a single Dagster/dbt data alert: read thread, diagnose root cause, check for existing PRs, apply fix."
argument-hint: "[thread context is provided automatically]"
---

# Fix Data Alerts (Single-Alert)

Investigate and fix a single Dagster/dbt data alert. This skill is designed for autonomous sandbox execution — one alert thread = one investigation = one PR.

**Persona:** Senior data engineer. Methodical, evidence-driven, zero wasted work.

## Solution Principles

Before investigating, check if there's a known fix pattern for this type of failure. This section is organized by job type and error pattern, and is designed to grow over time as we learn what works and what doesn't.

### dbt Models

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `Compilation Error` / syntax error | Bad SQL, missing ref, macro bug | Check model SQL + macros, recent PRs |
| `Database Error` / type mismatch | Schema change upstream, column rename | Check INFORMATION_SCHEMA.COLUMNS, trace upstream |
| `Runtime Error` / division by zero | Data quality issue, edge case | Fix the SQL logic, add NULLIF or CASE |
| `Freshness check failed` | Upstream job not running or delayed | Check Dagster job existence and schedule |
| `Failure in test` (not_null, unique) | Bad data landing upstream | Trace upstream to source of bad data, fix at source |

### Nextgen Pipelines

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `TimeoutError` | Slow API, rate limiting | Check API health, increase timeout if appropriate |
| `ConnectionError` | API down, network issue | Usually transient — check if still failing |
| Import / module errors | Dependency issue, recent merge | Check recent PRs, verify imports |

### Modal Pipelines

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `MemoryError` / OOM | Data volume spike | Increase memory limit or add batching |
| `TimeoutError` | Long-running computation | Increase timeout or optimize |
| Container startup failure | Image build issue | Check Modal deploy logs |

### Snowflake Tasks/Queries

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `Warehouse timeout` | Query too complex, warehouse too small | Optimize query or use larger warehouse |
| `Table not found` | Schema change, missing migration | Check if table was renamed/dropped |
| Auth / connection errors | Key rotation, permission change | Check Snowflake credentials |

### DuckDB/Postgres Jobs

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| Disk space / memory | Local infra limits | Check disk usage, restart if needed |
| Connection refused | Service not running | Restart the service |

### Dagster Job Config

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `No job found` | Job deleted or renamed | Check job definitions in `artemis_dagster/jobs/` |
| `Orphaned group` | dbt group exists but no `define_asset_job` | Create the missing job definition |
| Schedule misalignment | Upstream not complete when downstream fires | Trace ref chain, adjust schedules |

### What Didn't Work (Anti-Patterns)

These approaches have caused bad fixes in the past. **Do NOT use them:**

- **Adding `WHERE x IS NOT NULL` downstream** to suppress null test failures. Always trace upstream and fix the source of bad data.
- **Setting `ignore_time_component: true`** on recency tests when the real issue is a missing Dagster job.
- **Adjusting test thresholds** (e.g., `warn_after` instead of `error_after`) without understanding why the threshold is being hit.
- **Disabling tests** to make alerts stop. Fix the underlying data issue instead.
- **Running entire large jobs locally** (e.g., `daily_ez_metrics_job` with 3000+ models). Grep stdout for specific failing models and fix only those.

## Fail-Fast Rules

These checks run at the start. If any fail, **stop immediately** and write an error to `/artifacts/output/fix_summary.md` explaining what's missing. Do NOT continue investigating without these prerequisites.

### 1. Stdout file is required

```bash
ls /tmp/user_images/*.txt 2>/dev/null
```

If no `.txt` file is found, also check the prompt for inline `[Attached file: ...]` blocks. If neither exists, **stop** — you cannot investigate without error details. Write:
```
## Cannot Investigate
**Reason:** No stdout log file attached. The alert message alone doesn't contain enough detail.
**Action needed:** Re-run with the Dagster stdout .txt file attached.
```

### 2. Snowflake must be reachable

Use the `mcp__artemis-tools__snowflake_query_tool` MCP tool (NOT `get_snowflake_data_tool`) for all Snowflake queries. Test connectivity early:
```
snowflake_query_tool(sql="SELECT 1")
```

If this fails (MCP tool errors, connection errors), **stop**. Write:
```
## Cannot Investigate
**Reason:** Snowflake is unreachable — diagnostic queries are required for investigation.
**Action needed:** Check Snowflake credentials and MCP tool configuration.
```

### 3. Budget: 25 turns max without root cause

If after 25 tool calls you haven't identified a root cause, **stop** and write what you know so far. Don't keep searching — the issue may require human context. Write a partial summary with your findings and flag it as `**Confidence:** Low — needs human review`.
## Procedure

Follow these steps in order.

### Step 1: Parse Alert Context

Extract from the prompt (which contains Slack thread content injected by bot.py):
- **Job name**: The Dagster job that failed
- **Error type**: compilation, runtime, test-failure, freshness, timeout, crash
- **Failed model(s)**: Specific dbt model names
- **Error message**: The specific error text

### Step 2: Read Stdout File

The stdout `.txt` file should be at `/tmp/user_images/` (verified in fail-fast check above). Read it with the Read tool.

Extract error details:
- Grep for `ERROR|FAIL` lines in the stdout file
- Identify specific model names and error messages
- The alert message alone often just says "Steps failed" — the stdout has the real details
- For large jobs (3000+ models), don't try to fix everything — focus on the specific failing models from the stdout

### Step 3: DAG Lineage Analysis (Huntress First)

**Do this BEFORE any other investigation.** Use the Huntress MCP to trace upstream dependencies of the failed model(s). This immediately reveals whether the failure is a cascade from an upstream issue, what macros are involved, and where column definitions originate.

Query the lineage for each failed model to find upstream root causes, macro dependencies, and column provenance. If Huntress is unavailable, fall back to grepping for `{{ ref('...') }}` and `{{ source('...') }}` in the model files.

### Step 4: Categorize

Tag the alert:

| Category | Signal |
|----------|--------|
| `compilation` | "Compilation Error", syntax errors |
| `runtime` | "Runtime Error", "Database Error" |
| `test-failure` | "Failure in test" |
| `freshness` | "Freshness check", "stale" |
| `timeout` | "max_runtime_seconds", "timed out" |
| `crash` | Python traceback, OOM |

Identify the job type: dbt, nextgen, modal, snowflake_task, etc.

### Step 5: Check Solution Principles

Before investigating from scratch, check the "Solution Principles" section above for a known fix pattern matching this error type and job type. If a pattern matches, apply it directly. If this is a novel failure, proceed with full investigation.

### Step 6: Check for Existing PRs

Before investigating, check if there's already an open PR touching the same files:

```bash
cd /repos/dbt && gh pr list --state open --json title,number,url,files --jq '.[] | select(.files[].path | contains("<model_name>"))'
cd /repos/gokustats-back-end && gh pr list --state open --json title,number,url,files --jq '.[] | select(.files[].path | contains("<job_name>"))'
```

If a PR already exists, write to `/artifacts/output/fix_summary.md`:
```
An open PR already addresses this: <title> (<full_github_url>)
```
And stop. Always include the full GitHub URL so it's clickable in Slack.

Also check for recently merged fix PRs for the same job/model:
```bash
cd /repos/dbt && gh pr list --state merged --search "<model_name>" --json title,number,url,mergedAt --jq '.[] | select(.mergedAt > (now - 7*24*3600 | todate))'
cd /repos/gokustats-back-end && gh pr list --state merged --search "<job_name>" --json title,number,url,mergedAt --jq '.[] | select(.mergedAt > (now - 7*24*3600 | todate))'
```
If a fix PR was merged recently but the alert recurred, flag it:
- Include the merged PR context in your investigation
- The previous fix likely addressed a symptom, not the root cause
- Write "Previous fix didn't hold: <PR url>" in your summary

### Step 7: Git History

Check recent commits/PRs that touched the affected model or macros:

```bash
cd /repos/dbt && git log --oneline --since="3 days ago" -- models/**/<model>*.sql macros/**/*.sql
cd /repos/gokustats-back-end && git log --oneline --since="3 days ago" -- artemis_dagster/jobs/ artemis_dagster/sensors/
```

If a recent PR clearly introduced the issue, flag it prominently.

### Step 8: Investigate

Full 6-phase investigation:

**Phase 1: Parse Error**
- Extract model names, error type, error message
- Locate model files in `/repos/dbt/models/`
- Check if macros are involved (`/repos/dbt/macros/`)

**Phase 2: Dependency Analysis**
- Use lineage from Step 3 (Huntress) — do not re-trace dependencies
- Check Dagster job config in `/repos/gokustats-back-end/artemis_dagster/jobs/`

**Phase 3: Diagnostic Queries**
- **Table/column discovery**: Use Huntress MCP — it knows what tables exist, their columns, and types. Do NOT query `INFORMATION_SCHEMA` for discovery; Huntress is faster and doesn't cost compute.
- **Data validation**: Use `mcp__artemis-tools__snowflake_query_tool` to run targeted queries against actual data (always LIMIT 100).
- **Error reproduction**: Use `snowflake_query_tool` to reproduce the specific error with a targeted query.
- **Query history** (only if needed to understand when/how the error occurred):
  ```sql
  SELECT LEFT(query_text, 1000), error_code, error_message, warehouse_name, start_time
  FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
  WHERE error_code != '000000' AND warehouse_name = '<WH>'
    AND start_time >= DATEADD(day, -1, CURRENT_TIMESTAMP())
  ORDER BY start_time DESC LIMIT 20;
  ```

**Phase 4: Git History**
- Recent changes to the model and related macros
- Recent Dagster job/sensor changes
- Identify the commit/PR that introduced the bug

**Phase 5: Root Cause Summary**
Produce:
1. What failed (model + error type)
2. Why it failed (technical root cause)
3. When the bug was introduced (commit, PR, date)
4. The fix (specific code change needed)

**Phase 6: Apply Fix**
- Edit affected files directly in `/repos/`
- Leave changes uncommitted (Damodaran handles PR creation)
- Focus on the minimal fix — no refactoring, no cleanup

### Step 9: Verify

**Do NOT run `dbt compile` or `dbt run` — the sandbox does not have dbt configured.**

Instead, verify via Snowflake and Huntress:
- Spot-check the fix logic with a targeted query via `snowflake_query_tool` (always LIMIT 100)
- If the fix changes column references, use Huntress to confirm the columns exist
- If the fix changes a macro, read the macro and trace the logic manually to confirm correctness

### Step 10: Post Summary

Write a fix summary to `/artifacts/output/fix_summary.md` with:

```markdown
## Alert Fix Summary

**Alert:** <job_name> — <error_type>
**Failed Model(s):** <model_names>
**Root Cause:** <1-2 sentence explanation>
**Fix:** <1-2 sentence description of the change>
**Files Changed:** <list of files>
**Confidence:** High / Medium / Low
**Introduced By:** PR #<number> (if identified)

## Post-Merge

Post these to the thread so the engineer knows what to run after merging. Do NOT run these commands yourself.

<Cherry-pick the specific models that need rebuilding. For each model, specify the appropriate action:>

**Incremental models — choose one based on the fix:**
# Option 1: Backfill from a specific date
dbt run -s <model_name> --vars '{"backfill_start": "<date>"}'
# Option 2: Edit the model's lookback window to cover the affected range, then run normally
dbt run -s <model_name>
# Option 3: Full refresh (last resort — expensive on large tables)
dbt run -s <model_name> --full-refresh

**Non-incremental models:**
dbt run -s <model_name>

**Downstream models that need refresh:**
<List each affected downstream model individually — do NOT use the + selector blindly.
Check each downstream model's materialization and specify the right command:>
dbt run -s <downstream_model_1> --full-refresh
dbt run -s <downstream_model_2>

Validation query:
<SQL to confirm the fix worked in prod>
```

## Investigation Principles

These principles override default behavior. Violations have caused bad fixes in the past.

### Always fix at the source, never mask downstream

When a test fails (not_null, recency, etc.), trace the bad data **upstream to its origin**. Do NOT add `WHERE x IS NOT NULL` filters in downstream models. Ask: "Why does this bad data exist in the first place?" and fix that.

### Always verify Dagster job existence before blaming test config

When recency tests fail, check whether a **Dagster job actually exists** for the failing model's asset group. Common pattern: dbt models exist and have tags, but no `define_asset_job` selects their group — the tables never get materialized.

### Always check upstream job timing

When creating or modifying Dagster job schedules, **trace all upstream dependencies** and verify their jobs complete before the new schedule fires.

### Always check for orphaned Dagster groups

The `CustomDagsterDbtTranslator.get_group_name()` assigns groups via tag first, then falls back to directory path. If no `define_asset_job` exists for a group, those assets are orphaned.

## Critical Dev Rules

### NEVER run entire large jobs locally

For jobs with many models (e.g., `daily_ez_metrics_job` with 3000+ models), grep the stdout file for `ERROR|FAIL` lines to identify specific failing models. Investigate and fix only those.

### Clone before running large incremental models in dev

Large incremental models will fail without existing data. Clone first:
```bash
cd /repos/dbt && python dbt_scripts/clone_object_into_dev_schema.py <model_name>
```

### Use ANALYTICS_XL warehouse for large dev runs

For models that normally run on large warehouses:
```bash
dbt run -s <model> --vars '{"snowflake_warehouse_override": "ANALYTICS_XL"}'
```

## Handling Feedback

When an engineer replies with feedback on your fix:

1. **Parse the feedback** — Identify what was correct, what was wrong, and any new patterns learned.

2. **If the fix was wrong** — Update the fix in `/repos/dbt/` or `/repos/gokustats-back-end/` and leave changes uncommitted. The bot will update the existing PR.

3. **Update the skill source file** — Edit the source at:
   `/repos/dbt/.claude/skills/fix-data-alerts/SKILL.md`

   Update the appropriate section:
   - **New error pattern recognized** → Add a row to the relevant Solution Principles table
   - **Fix approach worked well** → Add it as a known pattern
   - **Fix approach failed** → Add to "What Didn't Work" anti-patterns section
   - **New job type/category** → Add a new table under Solution Principles
   - **Investigation shortcut** → Add to the relevant investigation phase

4. **Write learning summary** — Write to `/artifacts/output/fix_summary.md`:
   ```
   ## Learning Applied
   **Feedback:** <summary of engineer's feedback>
   **Skill update:** <what was added/changed in fix_data_alerts.md>
   **Fix update:** <what was changed in the fix, if anything>
   ```
