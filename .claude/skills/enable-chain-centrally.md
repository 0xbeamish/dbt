---
name: enable-chain-centrally
description: Enable a NextGen EVM chain in unified tables (GOLD.EVM.FACT_*) by updating evm_chains_config.sql and running builds
argument-hint: "<chain> [fact_types... | --all-facts]"
---

# Enable Chain Centrally

Enable a NextGen EVM chain in the unified `GOLD.EVM.FACT_*` tables by updating `evm_chains_config.sql`, building the unified models, and verifying the results.

## Usage

```
/enable-chain-centrally <chain> [fact_types...]
/enable-chain-centrally <chain> --all-facts
```

## Arguments

- `chain` (required): Chain name -- must match the `name` field in `evm_chains_config.sql` (e.g., `monad`, `bsc`, `sonic`)
- `fact_types` (optional): Space-separated list from: `blocks`, `events`, `traces`, `transactions`. Defaults to `events` only.
- `--all-facts`: Enable all four fact types: `blocks`, `events`, `traces`, `transactions`.

## Examples

```
/enable-chain-centrally monad events transactions
/enable-chain-centrally bsc events transactions blocks traces
/enable-chain-centrally sonic --all-facts
```

## Valid Fact Types

Only these four values are valid: `blocks`, `events`, `traces`, `transactions`

---

## Workflow

Execute these five phases in order. Do not skip phases.

### Phase 1: Preflight

1. Read `nextgen_dbt/macros/config/evm_chains_config.sql` to find the chain entry.
   - If the chain name does not exist in the config, STOP and tell the user. List available chain names for reference.
   - Note the current `available_facts` (what Gold models exist) and `enabled_facts` (what's active in unified).

2. Determine which fact types to enable:
   - If `--all-facts` was passed, use the chain's `available_facts` list (not all four — only what has Gold models).
   - If specific fact types were passed, validate each is in the chain's `available_facts`. STOP if any are not available — the Gold model doesn't exist.
   - If no fact types were passed, default to `['events']`.
   - Identify which requested types are NEW (not already in the chain's `enabled_facts` list) vs already active.

3. For each requested fact type, use the `/snowflake-query` skill to run these checks:

   **Check Gold table exists and has data:**
   ```sql
   SELECT table_name, row_count
   FROM GOLD.INFORMATION_SCHEMA.TABLES
   WHERE table_schema = '<CHAIN_UPPER>'
     AND table_name = 'FACT_<TYPE_UPPER>'
   LIMIT 10;
   ```
   - If Gold table has 0 rows or does not exist, STOP and warn: "Chain needs Gold build first. Run the Gold model before enabling in unified tables."

   **Check if chain already exists in unified table:**
   ```sql
   SELECT COUNT(*) as cnt
   FROM GOLD.EVM.FACT_<TYPE>
   WHERE chain = '<chain_lower>'
   LIMIT 1;
   ```

4. Estimate backfill tier based on Gold table row counts:
   - **Small**: < 500M total events across all requested types
   - **Medium**: 500M - 5B
   - **Large**: 5B+

5. Display a preflight report:

   ```
   ## Preflight Report: <chain>

   | Fact Type     | Gold Rows     | Already in Unified? | Status     |
   |---------------|---------------|---------------------|------------|
   | events        | 1,234,567,890 | No                  | NEW        |
   | transactions  | 987,654,321   | No                  | NEW        |
   | blocks        | 45,000,000    | Yes (already there) | SKIP       |

   Estimated tier: Medium (1.2B rows to backfill)
   Config changes needed: Add events+transactions to facts list

   Proceed? (y/n)
   ```

   Wait for user confirmation before continuing.

### Phase 2: Config Change

1. Edit `nextgen_dbt/macros/config/evm_chains_config.sql`:
   - Update the chain's `enabled_facts` list to include the requested types.
   - **MERGE rule**: If the chain already has some fact types in `enabled_facts`, merge new ones into the existing list. Never remove existing active types.
   - Preserve the ordering convention: `['blocks', 'events', 'traces', 'transactions']` (alphabetical).

2. Show the diff to the user for review. Use `git diff` on the file.

### Phase 3: Build

1. For each **newly added** fact type (skip types that were already in the unified table), use the `/dbt` skill to run from `nextgen_dbt/`:

   ```bash
   cd nextgen_dbt && source syncenv && dbt run -s fact_evm_<type>
   ```

   **NEVER use `--target prod`.** Always run in dev.

2. If the chain is **Large tier** (5B+ rows), warn the user:
   > "This chain has 5B+ rows. The backfill will be long. Consider running one fact type at a time and monitoring progress."

3. Report progress after each build completes. Include dbt output summary (success/error, time elapsed).

### Phase 4: Verification

After builds complete, use the `/snowflake-query` skill to verify each newly added fact type:

1. **Row count in unified:**
   ```sql
   SELECT COUNT(*) as rows
   FROM GOLD.EVM.FACT_<TYPE>
   WHERE chain = '<chain_lower>'
   LIMIT 1;
   ```

2. **Date range in unified:**
   ```sql
   SELECT MIN(block_date) as earliest, MAX(block_date) as latest
   FROM GOLD.EVM.FACT_<TYPE>
   WHERE chain = '<chain_lower>'
   LIMIT 1;
   ```

3. **Gold vs unified comparison:**
   ```sql
   SELECT 'unified' as src, COUNT(*) as rows
   FROM GOLD.EVM.FACT_<TYPE>
   WHERE chain = '<chain_lower>'
   UNION ALL
   SELECT 'gold' as src, COUNT(*) as rows
   FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE_UPPER>
   LIMIT 10;
   ```

4. Display a verification report:

   ```
   ## Verification Report: <chain>

   | Fact Type     | Gold Rows     | Unified Rows  | Match? | Date Range                    |
   |---------------|---------------|---------------|--------|-------------------------------|
   | events        | 1,234,567,890 | 1,234,567,890 | YES    | 2021-01-01 to 2026-03-09      |
   | transactions  | 987,654,321   | 987,654,321   | YES    | 2021-01-01 to 2026-03-09      |
   ```

5. **Flag anomalies** -- warn the user if any of these occur:
   - Row count mismatch > 5% between Gold and Unified
   - NULL or missing date range values
   - 0 rows in unified after build
   - Any fact type that was expected but missing

### Phase 5: Summary

Display a final summary:

```
## Summary: <chain> enabled in unified tables

Config file: nextgen_dbt/macros/config/evm_chains_config.sql
  - enabled_facts: [] -> ['events', 'transactions']

Rows added:
  - fact_evm_events: +1,234,567,890 rows
  - fact_evm_transactions: +987,654,321 rows

Remaining fact types not yet enabled: blocks, traces

Recommended next steps:
  - Commit the config change and open a PR
  - After merge, prod Dagster run will backfill automatically
  - To enable remaining types later: /enable-chain-centrally <chain> blocks traces
```

---

## Key Rules

- Always use the `/snowflake-query` skill for SQL queries. Include LIMIT clauses per CLAUDE.md rules.
- Always use the `/dbt` skill for dbt commands.
- **NEVER** run `dbt run` with `--target prod`.
- If a Gold table has 0 rows, **STOP** and warn. The chain needs its Gold pipeline built first.
- The `build_evm_union_all_sql` macro automatically detects new chains (not yet in the target table) and performs a full backfill. No special handling is needed for first-time enablement -- just enable the chain in config and run the unified model.
- The config file is: `nextgen_dbt/macros/config/evm_chains_config.sql`
- The unified models are: `nextgen_dbt/models/chains/evm/_all/fact_evm_{blocks,events,traces,transactions}.sql`
- The macro that consumes the config is: `nextgen_dbt/macros/sql_operations/build_evm_union_all_sql.sql`

## Key Files

| File | Action |
|------|--------|
| `nextgen_dbt/macros/config/evm_chains_config.sql` | Read current config, modify `enabled_facts` list |
| `nextgen_dbt/models/chains/evm/_all/fact_evm_*.sql` | Run these models via dbt |
| `nextgen_dbt/macros/sql_operations/build_evm_union_all_sql.sql` | Reference only -- understand how config drives UNION ALL generation |
