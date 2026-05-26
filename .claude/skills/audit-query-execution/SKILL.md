---
name: audit-query-execution
description: "Use after any multi-statement Snowflake operation (dbt run, manual DDL/DML batch, backfill, migration, cascade-refresh, registry reset) to audit whether intent matched actual execution via byte-perfect cross-reference of intent → compiled SQL → QUERY_HISTORY, producing a 4-section deviation verdict report."
---

# Audit Query Execution

Post-execution byte-perfect audit of a Snowflake operation against the operator's stated intent. Three evidence sources, four report sections, one deviation verdict.

**Persona:** Pipeline / data engineer who has just fired a multi-statement operation in prod and needs to prove — not assume — it matched intent before declaring complete. Methodical, evidence-first. The audit is finished when every diverged byte is accounted for, not when the dbt log says "Completed successfully."

## Why this skill exists

The dbt log tells you what Jinja decided. The Snowflake query history tells you what actually executed. A correct dbt log with wrong compiled SQL is worse than an error — it's silent data corruption. The catalyst statement of this discipline lives in `nextgen_dbt/models/core/evm/CLAUDE.md` ("Validation Ethos" section, ~L93-180), motivated by the `topic_0 IN (...)` vs `artemis_event_id IN (...)` bug that was invisible in dbt logs but deleted 66B rows. This skill operationalizes that ethos into a step-by-step recipe with concrete templates, generalized to any multi-statement operation (not just dbt; not just cascade-refresh).

## Reconciliation against existing skills

| Skill / Reference | Relationship to this skill |
|---|---|
| `nextgen_dbt/models/core/evm/CLAUDE.md` "Validation Ethos" + "Validation Workflow" (L93-180) | Canonical statement of principles + reference QUERY_HISTORY query templates. This skill operationalizes those principles into a generic recipe; cross-link, do NOT duplicate. |
| `/cascade-refresh-stale-chain` | A specific multi-statement operation pattern (cleanout DDL + chain-scoped dbt run). Its recovery procedure ends with: "now invoke `/audit-query-execution` against the cascade you just fired." One invocation pattern of this skill. |
| `/fix-data-alerts` + `/investigate-alert` | Upstream of "what fix to apply." This skill is downstream — audits whether the fix matched intent before declaring the alert resolved. |
| `/trace-contract-pair-upstream` | Different scope (semantic divergence triage between data arms — legacy / parity / nextgen). Composable, not overlapping. |
| `.claude/skills/onboard-nextgen-chain/utility-reset-metadata-recency-chains.md` (utility doc under the consolidated onboarding skill) | A specific registry-reset operation. After invoking it, audit via this skill — the registry UPDATE should appear in QUERY_HISTORY with the canonical predicate shape. |

**Conclusion: standalone — option (b).** No existing skill produces a post-execution audit report against stated intent. Specific runbooks (cascade-refresh, registry-reset, fix-data-alerts, etc.) invoke this skill at the end of their procedure.

## Intent spec — what the operator provides

The skill's deviation verdict gets sharper as the operator layers in expectations. Minimal spec works ("just report"); fuller spec catches more.

| Field | Required? | Shape | Example |
|---|---|---|---|
| `statements` | One of (`statements` or `descriptor`) required | List of exact DDL/DML text the operator fired | `["DELETE FROM GOLD.EVM.FACT_BLOCKS WHERE LOWER(chain) = 'stable';", "UPDATE CORE.REGISTRY.METADATA_RECENCY SET …"]` |
| `descriptor` | Alt to `statements` | Plain English description of the operation's scope | "Cleanout of stable rows across 7 GOLD.EVM.* base tables + reset of 53 metadata_recency rows for chain='stable'" |
| `dbt_invocation` | Optional | dbt CLI invocation that produced the operation | `dbt run --target prod --select group:stable fact_evm_blocks fact_evm_events ... --vars '{"fully_backfill_chains":["stable"]}'` |
| `time_window_start_utc` | Required | UTC start of the operation, ISO-8601 | `2026-05-25T18:23:00Z` |
| `time_window_end_utc` | Required | UTC end of the operation (include slack — operation end + a few minutes) | `2026-05-26T00:50:00Z` |
| `snowflake_user` | Required | Snowflake `user_name` value as it appears in `ACCOUNT_USAGE.QUERY_HISTORY` | `CHRIS_ROGERS` (note: not the email; the underscored form in many setups) |
| `expected_warehouses` | Optional | List of warehouses the operation should have hit | `["NEXTGEN_STABLE_SMALL", "NEXTGEN_EVM_LARGE", "NEXTGEN_EVM_XL", "X_SMALL"]` — anything outside this trips a flag |
| `expected_table_fqns` | Optional | List of FQNs the operation should have written to | `["GOLD.EVM.FACT_BLOCKS", "GOLD.EVM.FACT_EVENTS", ...]` — touches outside this list trip a flag |
| `expected_chain_scope` | Optional | Chain(s) the operation should be scoped to | `["stable"]` — predicates touching other chains trip a flag |
| `row_count_tolerance_pct` | Optional, default 0.1 | Tolerance for intent-vs-history row count drift (per cent) | `0.1` — drift ≤0.1% = `WITHIN_TOLERANCE`; greater = `EXCEEDS_TOLERANCE` |

Defaults policy: when an optional field is omitted, that dimension is reported (not flagged). Layer in expectations to convert "report" into "flag" for the dimensions that matter.

## Procedure

### Section 1 — Intent statements verification

For each statement in `intent.statements` (or each described action in `intent.descriptor`):

1. Pull from `SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY` for the time window + user, filtered by query type + textual fingerprint. Use the canonical query template — intent timestamps are already UTC with `Z` suffix per the intent spec, so parse directly as `TIMESTAMP_LTZ`:

    ```sql
    SELECT query_id, query_type, warehouse_name, warehouse_size,
           rows_inserted, rows_deleted, rows_updated,
           ROUND(total_elapsed_time/1000, 1) AS elapsed_sec,
           query_text,
           CONVERT_TIMEZONE('UTC', start_time) AS start_utc
    FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
    WHERE start_time >= '<time_window_start_utc>'::timestamp_ltz   -- e.g. '2026-05-25T18:23:00Z'::timestamp_ltz
      AND start_time <= '<time_window_end_utc>'::timestamp_ltz
      AND user_name = '<snowflake_user>'
      AND query_type IN ('DELETE','UPDATE','INSERT','MERGE','CREATE_TABLE_AS_SELECT','CREATE_VIEW','ALTER_TABLE')
      AND query_text ILIKE '%<fingerprint>%'
    ORDER BY start_time;
    ```

    Replace `<fingerprint>` with a unique substring identifying the statement (e.g., `LOWER(chain) = ''stable''`, or the target table name + WHERE clause). The `Z` suffix on the timestamp literals forces UTC interpretation regardless of session TZ — see *Failure mode 2* below.

2. For each match, verify byte-perfect:
    - Statement text matches intent (no widening, no missing predicate)
    - Predicate(s) match intent (no chain leak, no date leak)
    - Row counts within `row_count_tolerance_pct`

3. Cite each statement as a row in the Section 1 report table. If a statement is MISSING from QUERY_HISTORY → flag as deviation (or check ACCOUNT_USAGE latency per *Failure mode 1* below).

### Section 2 — Compiled SQL verification (dbt-driven operations only)

Skip this section if the operation was pure manual DDL (no dbt). For dbt-driven operations:

1. Read the compiled SQL at `<project-dir>/target/compiled/<project-name>/models/<path>/<model>.sql` for each affected model. This is the macro-expanded text dbt sent to Snowflake.

    The path varies by dbt project — `<project-dir>/<project-name>` examples for this repo:
    - `nextgen_dbt/` → `artemis_nextgen` (nextgen EVM models)
    - `.` (root) → `artemis_dbt` (legacy open-source models)
    - `iceberg/` → `artemis_dbt_iceberg`
    - `snowflake_closed_source/` → `artemis_snowflake_closed_source`

    The Bigquery + Postgres projects (`bigquery_eu/`, `bigquery_us/`, `dbt_postgres/`) also produce `target/`, but with different SQL semantics — this skill's compiled-SQL spot-check applies to the Snowflake projects above.

2. Read the run-wrapped SQL at `<project-dir>/target/run/<project-name>/models/<path>/<model>.sql` for each incremental model. This shows the full DELETE+INSERT shape including `build_chain_date_pred_filter` output (or analogous incremental-predicate macro for other projects).

3. Spot-check ONE representative model per layer **the operation touched** — typical EVM cascade examples: per-chain / unified / consumer / metrics / quality_hub. Skip layers the operation didn't write to (e.g., metrics + quality_hub for a STABLE cascade where those cubes are gated to `['ethereum']` only). For each layer that did get touched:
    - Macro expansion correctness (e.g., `build_evm_union_all_sql` placed exactly one branch on `where 1=1` for the chain we marked new; other branches on standard lookback)
    - DELETE predicate scope (`build_chain_date_pred_filter` widened ONLY the chains we asked for, not others)
    - INSERT projection (chain filter inherited from upstream view, no leak)

4. Cite ONE representative per touched layer in the Section 2 report. Don't paste every model — the representatives prove the macro pattern fired correctly across the layer.

**Artifact freshness caveat:** `target/compiled/` + `target/run/` get overwritten on every subsequent dbt invocation in the same project-dir. If a later dbt fire happened between the operation and audit, the artifacts no longer reflect what actually ran. See *Failure mode 4* below.

### Section 3 — QUERY_HISTORY cross-check

Two passes:

**Pass A — Warehouse × query_type aggregate** (overall shape):

```sql
SELECT warehouse_name,
       query_type,
       COUNT(*) AS n_queries,
       SUM(rows_inserted) AS total_inserted,
       SUM(rows_deleted)  AS total_deleted,
       SUM(rows_updated)  AS total_updated,
       ROUND(SUM(total_elapsed_time)/1000, 0) AS total_elapsed_sec,
       LISTAGG(DISTINCT warehouse_size, ', ') AS sizes_used
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= '<time_window_start_utc>'::timestamp_ltz   -- e.g. '2026-05-25T18:23:00Z'::timestamp_ltz
  AND start_time <= '<time_window_end_utc>'::timestamp_ltz
  AND user_name = '<snowflake_user>'
  AND query_type IN ('DELETE','UPDATE','INSERT','MERGE','CREATE_TABLE_AS_SELECT','CREATE_VIEW','ALTER_TABLE')
GROUP BY 1, 2
ORDER BY 1, 2;
```

**Pass B — Distinguish operator queries from concurrent background** (critical):

The user filter (`user_name`) often sweeps in CONCURRENT activity that wasn't part of the audited operation. Common case: Dagster Cloud + manual snow CLI share the same Snowflake user → Dagster's scheduled jobs land in the user filter alongside the operator's work. Distinguish by:

1. **FQN inspection** — for any warehouse that wasn't in `expected_warehouses`, list its query targets. If they're tables outside `expected_table_fqns`, they're concurrent activity (not the operation).
2. **Session ID** — if the operator captured their session_id at fire time, include it in the intent spec. Then filter by it.
3. **Query tag** — if the operator set `query_tag` via `ALTER SESSION SET QUERY_TAG = '...'` before firing, filter by it.

Cite the concurrent-activity carve-out explicitly in the Section 3 report ("NEXTGEN_EVM_4XL activity is concurrent Dagster background — confirmed via FQN inspection: all queries target METRICS.EVM.*, not our scope GOLD.EVM.*"). Failing to distinguish here turns the report into a false positive.

**Row-count reconciliation:**

For each (warehouse, target table) pair captured in the operation, sum the rows reported by Snowflake vs the rows reported by the operator (dbt log / snow CLI output / Phase 1 row counts). Use the canonical reconciliation shape:

```
intent_rows = <sum from operator's source-of-truth: dbt log, snow CLI output, etc.>
history_rows = <sum from ACCOUNT_USAGE row counts for the same query set>
drift_pct = abs(intent_rows - history_rows) / max(intent_rows, history_rows) * 100
status = WITHIN_TOLERANCE if drift_pct <= row_count_tolerance_pct else EXCEEDS_TOLERANCE
```

Small drift (< 0.1% by default) is expected from MERGE-internal row counting differences. Larger drift is a flag.

### Section 4 — Deviation verdict

List every divergence found in Sections 1-3, classified:

| Classification | Meaning | Action |
|---|---|---|
| `NONE` | Zero deviations across all 3 sections | Report clean. Operation matches intent byte-perfectly. |
| `WITHIN_TOLERANCE` | Row-count drift below threshold; or compiled SQL representative shows expected shape | Report as note; no action needed. |
| `SCOPE_LEAK` | A predicate touched a chain / table / partition not in expected scope | STOP. Investigate before declaring operation complete. Likely a missing filter or macro misbehavior. |
| `WAREHOUSE_DRIFT` | An unexpected warehouse tier (e.g., 4XL when only LARGE was expected) | Flag. Possible cause: full-refresh fired unexpectedly, or a model's `dynamic_warehouse_prehook` returned a tier outside the operator's plan. |
| `MISSING_STATEMENT` | An intended statement does NOT appear in QUERY_HISTORY | STOP. Either the statement never executed (snow CLI swallowed it silently) or ACCOUNT_USAGE latency is masking it (re-run audit in 30min — see *Failure mode 1*). |
| `COMPILED_SQL_DRIFT` | Compiled artifact for a model shows a different predicate / branch than intent expected | STOP. Likely a macro version mismatch, a missing `--vars` flag, or a config that wasn't where the operator thought. |
| `CONCURRENT_NOISE` | Activity captured by user-filter that is provably unrelated to the operation | Acknowledge in the report, carve out with FQN evidence, move on. Not a deviation. |

Target verdict: `NONE`. Anything else flags a follow-up — investigate before declaring the operation complete.

## Failure modes — explicit catches

The skill MUST handle these or it produces false-pass or false-fail reports.

### 1. ACCOUNT_USAGE latency (45 min - 3 hr per Snowflake docs)

`SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY` lags real-time by 45 min to 3 hours. Audit fired too soon returns "no data" for the most recent queries.

**Handling:** For time windows ending within the last 60 min, use `INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER` as a fallback. Per `nextgen_dbt/models/core/evm/CLAUDE.md` L142, this returns all sessions for the current user in real-time (last 7 days). For older windows, use `ACCOUNT_USAGE`. If a statement is `MISSING_STATEMENT` and the window is < 3hr old, advise the operator: "re-run audit in 30 min when ACCOUNT_USAGE catches up."

```sql
-- Real-time fallback (last 7 days, CURRENT LOGGED-IN USER, all sessions)
-- Use END_TIME_RANGE_START/END as table function args to pre-narrow the scan
-- and avoid the RESULT_LIMIT-before-WHERE truncation footgun (see Constraints below).
SELECT query_id, LEFT(query_text, 200) AS preview, query_type, execution_status,
       total_elapsed_time/1000 AS secs, rows_inserted, rows_deleted, rows_updated,
       warehouse_name, start_time
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER(
    END_TIME_RANGE_START => '<time_window_start_utc>'::timestamp_ltz,
    END_TIME_RANGE_END   => '<time_window_end_utc>'::timestamp_ltz,
    RESULT_LIMIT         => 10000   -- max; pre-narrow via END_TIME_RANGE_* is the safer lever
))
WHERE query_type IN ('DELETE','UPDATE','INSERT','MERGE','CREATE_TABLE_AS_SELECT','CREATE_VIEW','ALTER_TABLE')
ORDER BY start_time ASC;
```

**Constraints — two failure modes the fallback introduces that the `ACCOUNT_USAGE` path does NOT have:**

- **`RESULT_LIMIT` is applied BEFORE the `WHERE` filter.** Without `END_TIME_RANGE_*` args, the fallback returns the most-recent 100 (default) or 10000 (max) queries scanned descending — for a multi-hour operation followed by ~30 min of concurrent activity, the operation's queries can fall off the end of the scan. Always pre-narrow via `END_TIME_RANGE_START` / `END_TIME_RANGE_END`. Also always pass an explicit `query_type` filter in the `WHERE` clause — without it, SELECT noise pollutes the output.

- **The function returns CURRENT logged-in user's history only.** There is no `user_name = '<x>'` parameter analog to `ACCOUNT_USAGE.QUERY_HISTORY`'s. If the auditor's Snowflake session is logged in as someone different from the operation operator (e.g., auditing a teammate's fire), this fallback returns zero rows. In that case, wait for ACCOUNT_USAGE latency to clear and use the canonical path instead.

### 2. Session TZ ambiguity

Snowflake `start_time` is `TIMESTAMP_LTZ`. A bare `'2026-05-25 18:24:00'::timestamp_ntz` predicate gets interpreted in the session TZ — which depends on the operator's `TIMEZONE` session parameter, not UTC. A `CONVERT_TIMEZONE('UTC', '<session-tz>', ...)` wrap also fails silently if the second arg doesn't match the operator's actual session TZ — wrong-TZ shifts are not errors.

**Handling — canonical:** since the intent spec already provides `time_window_start_utc` / `time_window_end_utc` as `Z`-suffixed UTC literals, parse them directly as `TIMESTAMP_LTZ`. The `Z` suffix forces UTC interpretation regardless of session TZ — no session-TZ knowledge required.

```sql
-- WRONG — interprets in session TZ
WHERE start_time >= '2026-05-25 18:24:00'::timestamp_ntz

-- RIGHT — Z suffix forces UTC, session TZ irrelevant
WHERE start_time >= '2026-05-25T18:24:00Z'::timestamp_ltz
```

**Fallback when input lacks a `Z` suffix:** use `CONVERT_TIMEZONE('UTC', '<session-tz>', '<naive>'::timestamp_ntz)` with the OPERATOR's actual session TZ as the second arg. Verify session TZ via `SHOW PARAMETERS LIKE 'TIMEZONE' IN SESSION` (canonical). The `Z`-suffix path above sidesteps this footgun entirely — prefer it for any intent spec that captures UTC explicitly.

### 3. Concurrent activity sweeping into user-filter

User-scoped filters catch background processes that share the operator's Snowflake user. Common case: Dagster Cloud + manual `snow` CLI use the same `user_name` → Dagster's scheduled jobs land in the same QUERY_HISTORY filter.

**Handling:** In Section 3 of the report, distinguish operator queries from concurrent background via:
- FQN inspection (queries hitting tables outside `expected_table_fqns` are background)
- `session_id` filter (if operator captured + included in intent spec)
- `query_tag` filter (if operator set via `ALTER SESSION SET QUERY_TAG = '<intent-id>'` before firing)

Carve out the concurrent activity explicitly with evidence. Don't let it pollute the deviation verdict.

### 4. Compiled-SQL artifact freshness

`target/compiled/` and `target/run/` get overwritten on every subsequent `dbt run`/`dbt compile` invocation. Auditing after a later dbt fire means the artifacts no longer reflect what the operation actually executed.

**Handling:** Two options:
- **Snapshot immediately post-fire**: `cp -r nextgen_dbt/target/compiled/artemis_nextgen/models /tmp/op-snapshot-<ts>/compiled` before any subsequent dbt invocation
- **Fallback to QUERY_HISTORY**: `ACCOUNT_USAGE.QUERY_HISTORY.query_text` preserves the exact SQL Snowflake received, indefinitely. Use this as the authoritative artifact when target/ is stale. The trade-off: QUERY_HISTORY shows post-Jinja text, but not the Jinja macro structure — fine for byte-perfect verification, less useful for macro debugging.

Note in Section 2 of the report which source the compiled-SQL evidence came from.

### 5. Row-count reconciliation tolerance

dbt's MERGE-internal row counting differs slightly from Snowflake's `rows_inserted` (e.g., delete+insert strategy reports both as deletes-then-inserts but dbt log sums to a different total). Strict equality always fails.

**Handling:** Define `row_count_tolerance_pct` in intent spec (default 0.1%). Compute drift as percentage. Classify `WITHIN_TOLERANCE` vs `EXCEEDS_TOLERANCE`. The classification is the signal; raw drift values are evidence.

```
drift_pct = abs(intent_rows - history_rows) / max(intent_rows, history_rows) * 100
```

For very small operations (< 1000 rows), use absolute tolerance instead of percentage (operator's call — most cleanouts have millions of rows so percentage is fine).

## Output template — the 4-section report

The skill produces a markdown report with this exact section structure:

```markdown
QUERY EXECUTION AUDIT REPORT — <operation-name> (<time-window-summary>)

═══════════════════════════════════════════
SECTION 1 — Intent statements byte-by-byte (<N> statements)
═══════════════════════════════════════════

All <N> statements verified via SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY (<user>, <warehouse>). Row counts match intent reported counts. <predicate-summary>.

| # | Start UTC | Statement | Rows |
|---|-----------|-----------|------|
| 1 | <ts>      | <stmt>    | <n>  |
| ... |

TOTAL: <intent total>. Reconciles ✓

═══════════════════════════════════════════
SECTION 2 — Compiled SQL verification (representative per layer)
═══════════════════════════════════════════

Compiled artifacts at <target/compiled path>. <freshness note>. Verified byte-perfect for representative models per layer:

(A) <Layer 1> (representative: <model>)
<verification finding + cite of key predicate or branch>

(B) <Layer 2> (representative: <model>)
<...>

(C) <Layer 3> (representative: <model>)
<...>

═══════════════════════════════════════════
SECTION 3 — QUERY_HISTORY cross-check
═══════════════════════════════════════════

Warehouse × query_type breakdown:

| Warehouse | n_queries | sizes | elapsed (s) | scope |
|-----------|-----------|-------|-------------|-------|
| ...       | ...       | ...   | ...         | OPERATION (this audit) / CONCURRENT (background — see carve-out) |

<carve-out for any concurrent activity caught by user-filter>

Row reconciliation:
- Intent reported: <n_rows>
- QUERY_HISTORY sum: <n_rows>
- Drift: <pct>% — <WITHIN_TOLERANCE / EXCEEDS_TOLERANCE>

═══════════════════════════════════════════
SECTION 4 — Deviation verdict
═══════════════════════════════════════════

VERDICT: <NONE / WITHIN_TOLERANCE / SCOPE_LEAK / WAREHOUSE_DRIFT / MISSING_STATEMENT / COMPILED_SQL_DRIFT>

Specifically verified:
- <bulleted list of every dimension checked + outcome>
- <...>

<If verdict != NONE: investigation pointer for each deviation>
```

## Anti-patterns — do not do these

- **Skipping Section 2 because "the dbt log said success."** The dbt log says what Jinja decided; it doesn't say what Snowflake executed. The `topic_0` vs `artemis_event_id` 66B-row bug was invisible in dbt logs.
- **Trusting bare-timestamp filters on `ACCOUNT_USAGE`.** Always wrap in `CONVERT_TIMEZONE` or use relative dateadd. The session TZ is not UTC.
- **Treating concurrent-background activity as the operation's deviation.** Carve it out with FQN evidence in Section 3; never let it pollute Section 4.
- **Declaring `NONE` verdict without spot-checking compiled SQL.** Row counts can match while predicates are silently wrong. Spot-check at least one representative per layer.
- **Re-running audit while ACCOUNT_USAGE is still ingesting** without falling back to `INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER`. The "no data" return looks identical to "operation never ran" — different failure modes.

## Parallel invocation safety

The skill is read-heavy by design: it queries `ACCOUNT_USAGE.QUERY_HISTORY`, reads compiled SQL artifacts at `nextgen_dbt/target/compiled/` + `nextgen_dbt/target/run/`, and produces a terminal report. It does NOT open PRs, edit models, or commit to git. **Most parallel invocations are SAFE without additional isolation.**

Three edge cases warrant `git worktree` per invocation when running ≥2 audits concurrently:

1. **`dbt compile` race on `target/`.** If any invocation refreshes `nextgen_dbt/target/run/` mid-audit, parallel readers may see truncated / partial SQL. If all instances are auditing the SAME operation against the SAME compiled artifacts (e.g., re-running the audit after `dbt compile` completes), they share safely. If different audits (different operations, different intent specs), each instance needs its own `target/`.

2. **Shared cwd / env state.** Multiple Claude sessions in the same working directory can step on each other's bash state (cwd changes, env vars set in one session leaking to another, `snow` CLI session-cache collisions). Worktrees isolate the working directory per session.

3. **Future report persistence.** If a follow-up amendment adds report-to-file output (e.g., under `.claude/logs/audit-query-execution/<timestamp>-<intent-id>.md`), parallel invocations could collide on filenames. Worktrees solve this implicitly.

### Recipe for parallel invocation

```bash
# From the main dbt checkout
git worktree add ../dbt-audit-<intent-id> main
cd ../dbt-audit-<intent-id>
# invoke the skill here; isolated cwd + target/
```

When done:

```bash
cd <main checkout>
git worktree remove ../dbt-audit-<intent-id>
```

### When worktrees are NOT needed

- Single-audit invocations.
- Multiple invocations against the SAME operation (e.g., re-running the audit after ACCOUNT_USAGE latency catches up per *Failure mode 1* — all instances share the same `target/` snapshot + the same QUERY_HISTORY scope).
- Audits that never read `target/` (pure-DDL operations with `dbt_invocation` omitted from intent spec — the skill skips Section 2 entirely; no shared artifacts).

## Cross-references

- `nextgen_dbt/models/core/evm/CLAUDE.md` "Validation Ethos" + "Validation Workflow" (~L93-180) — canonical principles + reference query templates
- `SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY` — primary evidence source (lags 45min-3hr)
- `INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER` — real-time fallback (last 7 days)
- `nextgen_dbt/target/compiled/artemis_nextgen/models/<path>/<model>.sql` — compiled artifacts (overwritten on next dbt run)
- `nextgen_dbt/target/run/artemis_nextgen/models/<path>/<model>.sql` — run-wrapped artifacts (DELETE+INSERT shape for incrementals)
- Companion skill `/cascade-refresh-stale-chain` — one common invocation pattern; ends its Recovery procedure by invoking this skill
- Utility doc `.claude/skills/onboard-nextgen-chain/utility-reset-metadata-recency-chains.md` (consolidated under the onboarding skill, post Peter's consolidation refactor) — another invocation pattern; the registry UPDATE issued by that utility should appear in the audit report
- Worked example for this skill: `worked-example.md` in this directory
