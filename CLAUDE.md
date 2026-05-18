# CLAUDE.md

This file provides guidance to Claude Code when working with the Artemis dbt repository.

## Critical Rules

**These rules must NEVER be violated:**

- **Production target safety** — follow this table for `--target prod` operations:

  | Command | Safe? | Why |
  |---------|-------|-----|
  | `dbt compile --target prod` | **Yes** | Read-only, generates SQL only |
  | `dbt test --target prod` | **Yes** | Read-only queries |
  | `dbt run --target prod` (views) | **Yes** | Views are metadata-only, no data movement |
  | `dbt run --target prod` (tables/incremental) | **No — ask first** | Writes data to production, can be expensive and hard to reverse |
  | `dbt build --target prod` | **No — ask first** | Combines run + test; may include table/incremental models |
  | `dbt run --target prod --full-refresh` | **No — ask first** | Drops and recreates tables, irreversible |
- **`nextgen_dbt/` defaults to `--target dev`, not prod.** Its `profiles.yml` sets `target: dev`, so a bare `dbt run --project-dir nextgen_dbt` (or any command run from inside `nextgen_dbt/` without `--target`) writes to `<DB>_DEV` zero-copy clones (`GOLD_DEV`, `BRONZE_DEV`, …), not to prod. Those mirrors are refreshed daily by Dagster and are safe to write into freely. To hit real prod from `nextgen_dbt/`, **you must explicitly pass `--target prod`** — and then the table above applies. Other projects in this repo (root, `iceberg/`, `snowflake_closed_source/`) do not have this default; their bare commands go straight to prod. See `nextgen_dbt/CLAUDE.md` for the full mechanism.
- **NEVER use relative paths in models** - Always use `{{ ref('model_name') }}` or `{{ source('source_name', 'table_name') }}`
- **NEVER execute DROP or CREATE statements in Snowflake** - These DDL operations should only be performed by dbt or manually by the user. This includes `DROP TABLE`, `DROP VIEW`, `DROP SCHEMA`, `CREATE TABLE`, `CREATE VIEW`, `CREATE SCHEMA`, and all variants.
- **NEVER put SQL comments (`--`) inside Jinja `{{ config() }}` blocks** - dbt parses these as Python function calls where `--` is invalid syntax. Use Jinja comments (`{# ... #}`) outside the config block instead.
- **Every new Snowflake-targeting model MUST declare `snowflake_warehouse` in its `config(...)` block.** Falling back to the profile default at run time is not acceptable — it makes per-model resource sizing invisible and breaks credit attribution. Pick a warehouse from the set already in use across the repo (do not introduce a new warehouse without explicit approval); the right choice is usually the same warehouse the model's neighbors / DAG parents use. Applies to all four Snowflake projects (`/`, `nextgen_dbt/`, `iceberg/`, `snowflake_closed_source/`); does not apply to BigQuery or Postgres projects.
- **Tests inherit their warehouse from `dbt_project.yml`'s `tests:` block, NOT from the model they test.** dbt has no automatic "this test runs on the same warehouse as its parent model" rule — the two are configured independently. Each project should set a `tests: +snowflake_warehouse:` default in its own `dbt_project.yml` so tests don't fall through to the profile's `SMALL` warehouse (which is single-cluster with `MAX_CONCURRENCY_LEVEL=8` — saturates instantly under daily test load). Current defaults: `nextgen_dbt/` → `NEXTGEN_TESTING_MEDIUM`. Tests on TB-scale chain tables should still pin to the chain's own warehouse via per-test `config: snowflake_warehouse:` in `schema.yml`; per-test config wins over the project default. See `nextgen_dbt/CLAUDE.md` "Tests on Chain Tables" for the parity-test convention.
- **`models/edr/**` is NOT a real directory in this repo.** When `dbt ls` reports nodes under paths like `models/edr/dbt_artifacts/dbt_models.sql`, `models/edr/run_results/elementary_test_results.sql`, `models/edr/alerts/...`, etc., those entries come from the `elementary-data/elementary` package's macros — they are registered virtually by elementary, not authored as SQL files in this repo. Do **NOT** try to create files for them, edit them, or pin a `snowflake_warehouse` on them; they are managed entirely by the elementary package. If `dbt ls` shows them as missing a warehouse or some other config, that is expected and not a defect to fix here.

## Repository Structure

### dbt Projects

This repo contains multiple standalone dbt projects:

| Directory | Profile | Warehouse | Description |
|-----------|---------|-----------|-------------|
| `/` (root) | `snowflake-dagster` | Snowflake | Legacy open-source models |
| `nextgen_dbt/` | `snowflake-dagster` | Snowflake | Nextgen EVM chain models |
| `iceberg/` | `snowflake-dagster` | Snowflake | Iceberg table models |
| `snowflake_closed_source/` | `snowflake-dagster` | Snowflake | Internal closed-source models |
| `bigquery_eu/` | `bigquery-eu-dagster` | BigQuery (EU) | EU-region BigQuery models |
| `bigquery_us/` | `bigquery-us-dagster` | BigQuery (US) | US-region BigQuery models |
| `dbt_postgres/` | `dbt-postgres` | PostgreSQL | Dev ecosystems metrics |

Run dbt commands from the repo root using `--project-dir` for sub-projects:

```bash
# Root project (legacy)
dbt compile -s <model>

# Sub-projects
dbt compile --project-dir nextgen_dbt -s <model>
dbt compile --project-dir snowflake_closed_source -s <model>
dbt compile --project-dir bigquery_eu -s <model>
dbt compile --project-dir bigquery_us -s <model>
dbt compile --project-dir dbt_postgres -s <model>
```

## Environment Setup

```bash
source syncenv
```

## Snowflake Context

| Environment | Database | Schema |
|-------------|----------|--------|
| Production | `PC_DBT_DB` | `PROD` |
| Development (root / iceberg / snowflake_closed_source) | `PC_DBT_DB` | `DEV_<USERNAME>` |
| Development (`nextgen_dbt/`) | `<DB>_DEV` (e.g. `GOLD_DEV`, `BRONZE_DEV`, `SILVER_DEV`, `RAW_DEV`, `METRICS_DEV`) | matches prod schema |

For `nextgen_dbt/` the dev surface is **database-level**, not schema-level: each model with a `+database:` config in the dev_clone_databases allowlist gets routed to a `<DB>_DEV` mirror (zero-copy clone of prod, refreshed daily by Dagster). See `nextgen_dbt/CLAUDE.md` for the mechanism. The other projects still use the schema-suffix pattern.

**Always use full FQN in SQL queries:** `DATABASE.SCHEMA.TABLE`

```sql
-- Example: Always write queries like this
SELECT * FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_TRANSFERS LIMIT 10;

-- NOT like this
SELECT * FROM FACT_ETHEREUM_STABLECOIN_TRANSFERS LIMIT 10;
```

## Query Discipline

**All SQL queries must include LIMIT clauses to minimize data scanned.**

### When Running Queries (Claude's Own Exploration)

Always use appropriate LIMIT values based on the purpose:

| Purpose | LIMIT | Example |
|---------|-------|---------|
| Quick sanity check | 10 | `SELECT * FROM table LIMIT 10` |
| Pattern exploration | 100 | `SELECT DISTINCT col FROM table LIMIT 100` |
| Sample analysis | 1,000 | `SELECT * FROM table WHERE date > '2024-01-01' LIMIT 1000` |

```sql
-- CORRECT: Always include LIMIT
SELECT * FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_TRANSFERS
WHERE date >= '2024-01-01'
LIMIT 100;

-- WRONG: Never run unlimited queries on fact tables
SELECT * FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_TRANSFERS;
```

### When Providing Reference Queries to Users

All example queries provided to users **must include LIMIT clauses**:

```sql
-- Checking recent transfers
SELECT date, from_address, to_address, transfer_volume
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_TRANSFERS
WHERE date >= CURRENT_DATE - 7
LIMIT 100;

-- Aggregations are acceptable without LIMIT when grouped
SELECT date, SUM(transfer_volume) as daily_volume
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_TRANSFERS
WHERE date >= '2024-01-01'
GROUP BY date
ORDER BY date DESC
LIMIT 30;
```

**Exception:** Aggregations with `GROUP BY` that produce bounded result sets (e.g., daily summaries) may omit LIMIT if the date range is constrained.

## Workflow Guidelines

### Tracing Data Lineage

When investigating issues or explaining data flow, **always trace both upstream and downstream**:

1. **Identify upstream dependencies**: Find all `{{ ref() }}` and `{{ source() }}` calls
2. **Identify downstream dependents**: Search for models that `{{ ref() }}` the affected model
3. **Create a visual diagram**:

```
UPSTREAM                          AFFECTED                      DOWNSTREAM
source_table ──┐
               ├──▶ [fact_model] ──┬──▶ ez_metrics
ref_model ─────┘                   └──▶ downstream_agg
```

### Providing Example SQL

When helping users understand data or trace issues:

1. **Always include full FQN** (`PC_DBT_DB.PROD.<TABLE>`)
2. **Include diagnostic queries** for table metadata:

```sql
-- Check table state
SELECT table_name, row_count, created, last_altered
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD' AND table_name = '<TABLE_NAME>';

-- Check column types
SELECT column_name, data_type
FROM PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'PROD' AND table_name = '<TABLE_NAME>';
```

3. **Always include LIMIT clauses** (see [Query Discipline](#query-discipline))

### Understanding Data Scale

This repository processes **large-scale blockchain data**:

| Scale | Example |
|-------|---------|
| Small chain | ~1B observations |
| Large chain | ~100B+ observations |
| Single table | Can span years of blockchain history |

**Always consider:**
- Incremental models are preferred for large datasets
- Warehouse size matters - check `snowflake_warehouse` in model configs
- Date filters are critical for performance

### Cloning Tables for Incremental Development

To test incremental models without full refreshes, clone production tables into your dev schema:

```bash
python dbt_scripts/clone_object_into_dev_schema.py <model_name> [<model_name2> ...]
```

This script:
1. Looks up the production table for each model
2. Creates a zero-copy clone in your `DEV_<USERNAME>` schema
3. Allows you to run incremental models against existing data

**Example:**
```bash
# Clone a single model's table
python dbt_scripts/clone_object_into_dev_schema.py fact_ethereum_stablecoin_transfers

# Clone multiple models
python dbt_scripts/clone_object_into_dev_schema.py fact_ethereum_transfers fact_ethereum_events
```

## Naming Conventions

| Prefix | Purpose | Example |
|--------|---------|---------|
| `fact_` | Fact tables (events, transactions) | `fact_ethereum_stablecoin_transfers` |
| `ez_` | Aggregated metrics (user-friendly) | `ez_uniswap_metrics` |
| `dim_` | Dimension tables (reference data) | `dim_contracts` |
| `agg_` | Aggregations | `agg_daily_stablecoin_breakdown` |

### ez_metrics Tag Assignment

**CRITICAL:** When creating a new `ez_<name>_metrics` model, you **must** determine whether it is a **chain** (L1/L2 blockchain) or an **app** (protocol/application) and assign the correct tag:

- **Chains** (e.g., ethereum, solana, arbitrum, base): `tags=["chain_ez_metrics"]`
- **Apps** (e.g., aave, uniswap, lido, compound): `tags=["ez_metrics"]`

This distinction controls Dagster pipeline ordering. Chain TVL is the sum of protocol TVLs on that chain, so chain models must run **after** protocol models. Using the wrong tag will cause stale data or missing metrics.

## Data Sources

| Source | Prefix Pattern | Example |
|--------|----------------|---------|
| Flipside | `<CHAIN>_FLIPSIDE` | `ETHEREUM_FLIPSIDE.CORE.EZ_DECODED_EVENT_LOGS` |
| Dune | `<CHAIN>_DUNE` | `SEI_DUNE.LOGS` |
| Goldsky | Raw blockchain data | Via `{{ source() }}` |

## Common dbt Commands

```bash
dbt compile -s <model>           # Compile without running
dbt run -s <model>               # Run a specific model
dbt run -s +<model>              # Run model and all upstream
dbt run -s <model>+              # Run model and all downstream
dbt run -s +<model>+             # Run full lineage
dbt run -s <model> --full-refresh  # Full rebuild (not incremental)
dbt test -s <model>              # Run tests
dbt ls -s <model>                # List model and dependencies
```

## Making Recommendations

When suggesting dbt commands for fixes:

1. **Specify the working directory** (legacy vs nextgen)
2. **Include `--full-refresh`** if schema changes were made
3. **List models in dependency order** if multiple need rebuilding
4. **Never include `--target prod`** - recommend for manual execution only

```bash
# Example recommendation format:
# After merging, run the following from ~/dbt/:
dbt run -s fact_holyheld_transfers --full-refresh
dbt run -s +ez_holyheld_metrics
```

## Dev Schema Cleanup

If you are working with a human (not being called by another agent), consider asking near the end of a session — particularly if dbt commands were run — whether they'd like to clean up their dev schema. Something like:

> "Would you like me to clean up your dev schema before we wrap up?"

If they say yes, run:

```bash
cd ~/dbt && source .env.local && python dbt_scripts/clean_dev_schema.py
```

This is a nice-to-have, not a strict requirement. Don't worry about doing it every single time.
