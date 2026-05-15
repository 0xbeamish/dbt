# Investigation Procedure (Shared)

Referenced by both `fix-data-alerts` and `investigate-alert` skills. Read on demand during Phase 1.

## Step 0: Channel Context (before investigating)

If the caller provides surrounding `#data-alerts` channel context (or any other prior-investigation context), read it before starting to avoid duplicate work:

1. **Check for repeated failures** — if the same job has failed multiple times recently (same job name in other threads), this is likely the same root cause. Reference the earlier investigation thread instead of re-investigating from scratch.
2. **Check for human comments** — if someone in the channel or thread has said they're already working on a fix ("will push a PR", "looking into this"), note it in the summary and reduce investigation scope accordingly.
3. **Check for prior automated investigations** — if a prior root cause analysis exists for the same job in a recent thread, reference that analysis. Don't produce a duplicate write-up.

If a prior investigation covers this alert, write a short summary referencing the original thread and **stop**:
> "Same root cause as [earlier thread]. See investigation there. No new analysis needed."

## Anti-Patterns

These approaches have caused bad investigations in the past. **Do NOT use them:**

- **Adding `WHERE x IS NOT NULL` downstream** to suppress null test failures. Always trace upstream and fix the source.
- **Setting `ignore_time_component: true`** on recency tests when the real issue is a missing Dagster job.
- **Adjusting test thresholds** without understanding why the threshold is being hit.
- **Disabling tests** to make alerts stop. Fix the underlying data issue.
- **Guessing Snowflake FQNs** — always use Huntress to resolve actual table locations before writing any query.
- **Giving up after one tool error.** A single "Entity not found" or empty result means you used the wrong identifier or tool — not that the investigation is impossible. Try a different approach.

## Fail-Fast Rules

These run at the start. If any fail, **stop immediately** and write the output summary.

### 1. Run logs are required

Check in this order:
1. **Huntress** (if available) — if a run ID is in the prompt: `mcp__huntress__get_run_details(run_id="...")`
2. **Inline text in the prompt** — check for the run's stdout pasted directly, or `[Attached file: ...]` blocks
3. **Local log file** — any path the caller provided, or look in the skill's log directory (`<dbt-repo>/.claude/logs/fix-data-alerts/`) for a previously-dropped log

If none available, **stop**: "Cannot Investigate — no run logs. Provide the run ID or attach the stdout .txt file."

### 2. Snowflake must be reachable

Test early with `get_snowflake_data_tool(query="SELECT CURRENT_DATE()", database="PC_DBT_DB")`.

If it fails, **stop**: "Cannot Investigate — Snowflake unreachable."

**Known bug:** `'NoneType' object has no attribute 'find'` = MCP tool runtime bug, not connectivity. Flag as "Snowflake MCP tool broken" and rely on Huntress.

### 3. Budget

Budget varies by skill:
- `fix-data-alerts`: 25 turns general, 15 turns Snowflake-unreachable (includes fix + PR phases)
- `investigate-alert`: 20 turns general, 12 turns Snowflake-unreachable (investigation only)
- **Hard stop** if the same tool errors 3 times in a row

## Fast-Path: Build Succeeded + Tests Failed

**With triage context** (from orchestrator): root cause category and layer are already identified. Confirm with one `MAX(date)` query. **3-5 turns.**

**Without triage context**, check for the most common pattern (**5-8 turns**):
1. Check stdout: builds succeeded (row counts) + tests failed (`Failure in test`)
2. Identify which tests failed and on which models:
   - **recency/not_null on `ez_*_metrics`** -> likely upstream staleness. Query `MAX(date)` to confirm.
   - **unique test failures** -> possible incremental model bug (duplicate keys, bad `unique_key` config)
   - **not_null on non-metrics columns** -> possible schema change or bad upstream transformation
   - **threshold/custom tests** -> check if the threshold is still appropriate for current data volumes
3. For staleness: use Huntress to resolve FQN, then: `get_snowflake_data_tool(query="SELECT MAX(date) FROM <FQN> LIMIT 1", database="<DB>")`
4. If `MAX(date)` >1 day behind -> confirmed staleness. Read `solution-principles.md` to determine the layer (external vs. our code).

## Step 1: Parse Alert Context

Extract: job name, error type, failed model(s), error message.

**Important:** The **job name** (e.g., `daily_backed_finance_job`) is NOT the same as a model/entity name. Huntress entity tools (`get_dagster_runs`, `get_entity_details`, `get_lineage`) require a table name, FQN, or dbt unique_id — not a job name. Extract model names from the stdout file or `get_run_details` before calling entity tools.

## Step 2: Get Run Logs

**Preferred:** `mcp__huntress__get_run_details(run_id="<run_id>")` — returns job name, status, failed steps, error messages, and filtered stdout error lines.

**Fallback:** Read the local log file (caller-supplied path, or the most recent file under `<dbt-repo>/.claude/logs/fix-data-alerts/`) — but **never read the entire file**. Grep first:
```bash
grep -n 'ERROR\|FAIL\|Traceback' <log-file-path>
```
Then read only the relevant lines with offset/limit.

## Step 3: DAG Lineage (MANDATORY — Huntress First)

If you're using Glob/Grep to trace refs and sources, **STOP** — use Huntress instead.

1. **Resolve FQN**: `mcp__huntress__search_entities(query="<model_name>")`
2. **Trace upstream**: `mcp__huntress__get_lineage(identifier="<FQN>", direction="upstream", depth=3)`
3. **Check run history**: `mcp__huntress__get_dagster_runs(identifier="<FQN>", days=7)`

Fallback: grep for `{{ ref('...') }}` and `{{ source('...') }}` in model files.

## Step 4: Categorize

| Category | Signal |
|----------|--------|
| `compilation` | "Compilation Error", syntax errors |
| `runtime` | "Runtime Error", "Database Error" |
| `test-failure` | "Failure in test" |
| `freshness` | "Freshness check", "stale" |
| `timeout` | "max_runtime_seconds", "timed out" |
| `crash` | Python traceback, OOM |

## Step 5: Check Solution Principles

Read `solution-principles.md` for known fix patterns matching this error type and job type. If a pattern matches, apply directly. If novel, proceed with full investigation.

## Step 6: Check for Existing PRs

**Auth note:** Prefer the `gh` CLI (`gh auth status` to verify the caller is logged in). Fall back to `$GITHUB_TOKEN` + `curl` if `gh` is unavailable. If neither path works, skip this step and note "Duplicate PR check skipped — no GitHub auth available" in the output. Do not fail the investigation over this.

Search open PRs for the affected model/job name (title-only search — fetching per-PR file lists is too expensive at 100 PRs):

```bash
# Check dbt repo
gh pr list --repo Artemis-xyz/dbt --state open --limit 100 \
  --json title,url --jq '.[] | select(.title | test("<model_name>"; "i")) | "\(.title) — \(.url)"'

# Check gokustats repo
gh pr list --repo Artemis-xyz/gokustats-back-end --state open --limit 100 \
  --json title,url --jq '.[] | select(.title | test("<job_name>"; "i")) | "\(.title) — \(.url)"'
```

`curl` fallback (when `gh` is unavailable):

```bash
curl -s -H "Authorization: token $GITHUB_TOKEN" \
  "https://api.github.com/repos/Artemis-xyz/dbt/pulls?state=open&per_page=100" | \
  jq -r '.[] | select(.title | test("<model_name>"; "i")) | "\(.title) — \(.html_url)"'
```

If a PR exists, note: "An open PR already addresses this: \<title\> (\<url\>)".

Also check recently merged PRs:

```bash
gh pr list --repo Artemis-xyz/dbt --state merged --limit 10 \
  --json title,url,mergedAt --jq '.[] | select(.title | test("<model_name>"; "i")) | "\(.title) — \(.url)"'
```

If a fix was merged but the alert recurred: "Previous fix didn't hold: \<PR url\>".

## Step 7: Git History

Run from inside each repo's working tree. Only check the repos relevant to the failure.

```bash
# In the dbt repo (cd into it first):
git log --oneline --since="3 days ago" -- models/**/<model>*.sql macros/**/*.sql

# In the gokustats-back-end repo (cd into it first):
git log --oneline --since="3 days ago" -- artemis_dagster/jobs/ artemis_dagster/sensors/
```

## Step 8: Root Cause Investigation

**Part 1: Parse Error** — model names, error type, locate files
**Part 2: Dependency Analysis** — use Huntress lineage from Step 3 (don't re-trace)
**Part 3: Diagnostic Queries** — use Huntress for discovery, `get_snowflake_data_tool` for data validation (always LIMIT 100)
**Part 4: Git History** — identify the commit/PR that introduced the bug
**Part 5: Root Cause Summary** — what failed, why, when introduced, the recommended fix

## Investigation Principles

These override default behavior. Violations have caused bad investigations.

- **Fix at the source, never mask downstream.** Don't add `WHERE x IS NOT NULL` — find why bad data exists.
- **Verify Dagster job existence before blaming test config.** Models may have tags but no `define_asset_job` -> never materialized.
- **Check upstream job timing.** Trace dependencies, verify upstream completes before downstream fires.
- **Check for orphaned Dagster groups.** `CustomDagsterDbtTranslator.get_group_name()` assigns by tag then directory. No job -> orphaned.
- **Never abandon after a single tool error.** If a tool returns an error, diagnose why and fall back:
  - Wrong entity identifier -> extract correct model names from stdout or `get_run_details`
  - Huntress unavailable -> grep code for `{{ ref('...') }}` and `{{ source('...') }}`
  - Snowflake query fails -> check the SQL syntax, try a simpler query
  - Empty result -> widen the time range or check a different table
  A single error should cost 1-2 turns to route around, not end the investigation. Try at least 3 distinct approaches before concluding a path is blocked.
