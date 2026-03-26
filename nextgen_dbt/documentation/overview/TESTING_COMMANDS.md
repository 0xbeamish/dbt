# Testing Commands Guide

This guide covers how to use `test_mode`, `lookback_days`, and `--full-refresh` for development and testing.

---

## Quick Reference

| Command | Lookback | Use Case |
|---------|----------|----------|
| `dbt run --select model` | 3 days | Normal incremental run |
| `dbt run --select model --vars '{"test_mode": true}'` | 1 day | Quick dev iteration |
| `dbt run --select model --vars '{"lookback_days": 7}'` | 7 days | Custom window |
| `dbt run --select model --full-refresh` | All data | Full table rebuild |
| `dbt run --select model --full-refresh --vars '{"test_mode": true}'` | 1 day | Quick full refresh for testing |
| `dbt run --select model --full-refresh --vars '{"lookback_days": 30}'` | 30 days | Limited backfill |

---

## How It Works

All incremental models use `get_lookback_days()` to determine the date window:

```sql
{% set lookback_days = get_lookback_days() %}
```

**Priority order:**
1. Explicit `lookback_days` var → always wins
2. `test_mode: true` → 1 day (predicate: 2 days)
3. `--full-refresh` (no vars) → all data
4. Default → 3 days

**Filter behavior:**
- CTE filters use exact `lookback_days`
- Predicates use `lookback_days + 1` (safety buffer)
- When `lookback_days` is `none`, filters return `1=1` (no filtering)

---

## Development Workflows

### Quick Dev Iteration (1-Day Window)

Best for rapid testing during development:

```bash
# Single model
dbt run --select bronze_abstract_events --vars '{"test_mode": true}'

# With dependencies
dbt run --select +bronze_abstract_events --vars '{"test_mode": true}'

# Full refresh with test mode (drops table, loads 1 day)
dbt run --select bronze_abstract_events --vars '{"test_mode": true}' --full-refresh
```

**What happens:**
- `get_lookback_days()` returns `1`
- CTE filter: `block_date >= sysdate() - 1 day`
- Predicate: `block_date >= sysdate() - 2 days`
- Warehouse: Uses small warehouse (via `dynamic_warehouse_prehook`)

### Custom Lookback Window

For testing specific date ranges:

```bash
# 7-day window
dbt run --select bronze_abstract_events --vars '{"lookback_days": 7}'

# 30-day backfill
dbt run --select bronze_abstract_events --vars '{"lookback_days": 30}'

# Full refresh with 30-day limit (useful for large tables)
dbt run --select bronze_abstract_events --vars '{"lookback_days": 30}' --full-refresh
```

### Full Refresh (All Data)

For complete table rebuilds:

```bash
# Full refresh - loads ALL data
dbt run --select bronze_abstract_events --full-refresh

# Full refresh with test mode - loads 1 day only (quick test)
dbt run --select bronze_abstract_events --vars '{"test_mode": true}' --full-refresh
```

**Important:** `--full-refresh` without vars loads ALL data. Use `test_mode` or `lookback_days` to limit.

---

## Testing by Layer

### RAW Layer

RAW models ingest from external sources (Flipside, Goldsky, Dune):

```bash
# Test raw ingestion (1 day)
dbt run --select raw_abstract_events --vars '{"test_mode": true}'

# Full refresh raw (all historical data)
dbt run --select raw_abstract_events --full-refresh

# Limited full refresh (30 days)
dbt run --select raw_abstract_events --vars '{"lookback_days": 30}' --full-refresh
```

### Bronze Layer

Bronze models normalize and add chain metadata:

```bash
# Test bronze with upstream (raw + bronze)
dbt run --select +bronze_abstract_events --vars '{"test_mode": true}'

# Just bronze (assumes raw is populated)
dbt run --select bronze_abstract_events --vars '{"test_mode": true}'
```

### Silver Layer

Silver models enrich and standardize:

```bash
# Full pipeline test (raw → bronze → silver)
dbt run --select +silver_abstract_events --vars '{"test_mode": true}'
```

### Full Chain Test

Test entire chain pipeline:

```bash
# Abstract chain - all layers
dbt run --select tag:abstract --vars '{"test_mode": true}'

# Or by path
dbt run --select chains.evm.abstract --vars '{"test_mode": true}'
```

---

## Legacy Comparison Tests

The `compare_to_legacy` test validates data consistency between new Gold layer models and their corresponding legacy `FACT_*` tables in `PC_DBT_DB.PROD`. These tests are **mandatory** for all chain migrations where legacy tables exist. They are gated behind `var('run_legacy_comparison', false)` so they do not run during normal CI or `dbt build`.

### Running Legacy Comparison Tests

```bash
# Run legacy comparison tests for a specific chain
dbt test --select group:<chain> --vars '{"run_legacy_comparison": true}'

# Run for a specific gold model
dbt test --select gold_<chain>_blocks --vars '{"run_legacy_comparison": true}'

# Run with a custom lookback window (default: 3 days)
dbt test --select group:<chain> --vars '{"run_legacy_comparison": true, "lookback_days": 7}'

# Full scan (no lookback limit)
dbt test --select group:<chain> --vars '{"run_legacy_comparison": true, "lookback_days": 0}'
```

### Typical Workflow: Populate Gold Then Compare

```bash
# Step 1: Populate gold tables with test_mode (limited data)
dbt run --select group:<chain> --vars '{"test_mode": true}' --full-refresh

# Step 2: Run legacy comparison tests
dbt test --select group:<chain> --vars '{"run_legacy_comparison": true}'
```

### Running All Legacy Comparison Tests

```bash
# Run ALL legacy comparison tests across all chains
dbt test --select tag:legacy_comparison --vars '{"run_legacy_comparison": true}'
```

See [MACROS.md](./MACROS.md) (Section 7: Legacy Comparison Test) for full parameter reference, schema.yml examples, and troubleshooting.

---

## Verifying Results

### Check Row Counts by Date

```sql
-- Verify date filtering worked
SELECT DATE(block_timestamp) as block_date, COUNT(*) as row_count
FROM BRONZE.ABSTRACT.fact_events
GROUP BY 1
ORDER BY 1;
```

**Expected with `test_mode: true`:**
- Only yesterday and today's data (1-day lookback)

**Expected with default (3-day):**
- Last 3 days of data

### Compile and Inspect SQL

```bash
# Compile without running
dbt compile --select bronze_abstract_events --vars '{"test_mode": true}'

# Check compiled SQL
cat target/compiled/artemis_nextgen/models/chains/evm/abstract/goldsky/bronze/bronze_abstract_events.sql
```

Look for the filter clause:
```sql
-- With test_mode: true (lookback_days=1)
where block_timestamp >= dateadd(day, -1, sysdate())

-- With full-refresh (no vars)
where 1=1
```

### Test Filter Parity

Verify predicates and CTE filters are aligned:

```bash
dbt run-operation test_incremental_pred_cte_buffer_parity --args '{"lookback_days": 3}'
```

---

## Warehouse Sizing

The `dynamic_warehouse_prehook` automatically selects warehouse size:

| Condition | Warehouse |
|-----------|-----------|
| `test_mode: true` | Small |
| `--full-refresh` + `test_mode: true` | Small |
| `--full-refresh` (no test_mode) | Large |
| Normal incremental | Small |

---

## Common Issues

### Issue: Full refresh loading too much data

```bash
# Problem: This loads ALL historical data
dbt run --select model --full-refresh

# Solution: Add test_mode or lookback_days
dbt run --select model --full-refresh --vars '{"test_mode": true}'
dbt run --select model --full-refresh --vars '{"lookback_days": 30}'
```

### Issue: Test mode not working

Check that models use `get_lookback_days()`:
```sql
-- Correct
{% set lookback_days = get_lookback_days() %}

-- Wrong (ignores test_mode)
{% set lookback_days = var('lookback_days', 3) %}
```

### Issue: Unexpected date range in results

1. Verify the model was run AFTER code changes
2. Check compiled SQL for the actual filter
3. Remember: predicate uses `lookback_days + 1` (wider window for safety)

---

## Related Documentation

- [MACROS.md](./MACROS.md) - Detailed macro documentation
- [INCREMENTAL_STRATEGY.md](./INCREMENTAL_STRATEGY.md) - Incremental processing patterns
- [ARCHITECTURE.md](./ARCHITECTURE.md) - System architecture
