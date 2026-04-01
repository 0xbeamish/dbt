# Solution Principles

Known fix patterns organized by job type and error pattern. This file grows over time as we learn what works.

## dbt Models

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `Compilation Error` / syntax error | Bad SQL, missing ref, macro bug | Check model SQL + macros, recent PRs |
| `Database Error` / type mismatch | Schema change upstream, column rename | Check INFORMATION_SCHEMA.COLUMNS, trace upstream |
| `Runtime Error` / division by zero | Data quality issue, edge case | Fix the SQL logic, add NULLIF or CASE |
| `Freshness check failed` | Upstream job not running or delayed | Check Dagster job existence and schedule |
| `Failure in test` (not_null, unique) | Bad data landing upstream | Trace upstream to source of bad data, fix at source |

## Upstream Source Staleness

**Signal:** All dbt builds succeed, but recency or not_null tests fail on metrics columns.

**The key question is: WHERE is the staleness?** Trace the data lineage backward to find which layer stopped producing fresh data.

```
Layer 1: External source (NOT our code — no fix possible)
  BigQuery public datasets, third-party APIs (CoinGecko, DeFiLlama, etc.),
  blockchain RPC endpoints
  → "No Fix Needed" — wait for provider to resume

Layer 2: Extraction pipeline (OUR code — fixable in gokustats-back-end)
  Python extractors in artemis_dagster/extract_load/primary_sources/
  Chakra replication pipelines, S3 bulk loaders
  → Check if the extractor job ran and failed (separate Dagster job)
  → Check the extractor's logs for API errors, timeouts, auth failures
  → Fix the extractor code or config

Layer 3: dbt transformation (OUR code — fixable in dbt repo)
  Models in models/projects/<chain>/ or models/staging/<chain>/
  → Incremental model bugs: wrong is_incremental() filter, bad unique_key,
    watermark drift causing re-processing of old data instead of new
  → Schema mismatches: upstream column rename not reflected in model SQL
  → If dbt model has a bug that drops rows or produces stale data, fix the model

Layer 4: Landing/sync layer (OUR code — fixable in gokustats)
  PROD_LANDING tables, Snowflake sync jobs
  → Check if the sync job ran (Dagster run history via Huntress)
  → Check PROD_LANDING table freshness vs. the source it reads from
```

**If triage context is provided** (dispatched by the orchestrator), the root cause layer may already be identified. Trust it — confirm with one `MAX(date)` query and write the summary. Do NOT re-trace lineage from scratch.

**If no triage context** (manual @mention), diagnose the layer yourself:
1. Query `MAX(date)` on the failing model's table (Layer 3)
2. Query `MAX(date)` on its upstream source/landing table (Layer 2-3 boundary)
3. If both are stale at the same date → staleness is at Layer 1 or 2
4. Use Huntress `get_dagster_runs` to check if the extraction job ran successfully
5. If extraction job succeeded but data is still stale → Layer 1 (external, no fix)
6. If extraction job failed → Layer 2 (our code, check the failure and fix)

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `recency` test fails, extraction job succeeded | External source stale (Layer 1) | "No Fix Needed" — wait for provider |
| `recency` test fails, extraction job failed | Broken extractor (Layer 2) | Fix the extractor in gokustats-back-end |
| `recency` test fails, no extraction job exists | Missing pipeline (Layer 2) | Flag as missing infrastructure |
| Multiple chains fail with same pattern | Shared external dependency (Layer 1) | Group as one root cause, "No Fix Needed" |
| `not_null` on metrics columns, builds succeed | Upstream delivered partial/empty data | Check source table row counts, trace to Layer 1 or 2 |

## Nextgen Pipelines

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `TimeoutError` | Slow API, rate limiting | Check API health, increase timeout if appropriate |
| `ConnectionError` | API down, network issue | Usually transient — check if still failing |
| Import / module errors | Dependency issue, recent merge | Check recent PRs, verify imports |

## Modal Pipelines

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `MemoryError` / OOM | Data volume spike | Increase memory limit or add batching |
| `TimeoutError` | Long-running computation | Increase timeout or optimize |
| Container startup failure | Image build issue | Check Modal deploy logs |

## Snowflake Tasks/Queries

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `Warehouse timeout` | Query too complex, warehouse too small | Optimize query or use larger warehouse |
| `Table not found` | Schema change, missing migration | Check if table was renamed/dropped |
| Auth / connection errors | Key rotation, permission change | Check Snowflake credentials |

## DuckDB/Postgres Jobs

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| Disk space / memory | Local infra limits | Check disk usage, restart if needed |
| Connection refused | Service not running | Restart the service |

## Dagster Job Config

| Error Pattern | Likely Cause | Fix Approach |
|---------------|-------------|--------------|
| `No job found` | Job deleted or renamed | Check job definitions in `artemis_dagster/jobs/` |
| `Orphaned group` | dbt group exists but no `define_asset_job` | Create the missing job definition |
| Schedule misalignment | Upstream not complete when downstream fires | Trace ref chain, adjust schedules |
