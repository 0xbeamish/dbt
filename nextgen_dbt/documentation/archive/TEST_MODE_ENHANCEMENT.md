# Test Mode Enhancement Context

> **Status**: Solution designed. See [TEST_MODE_MIGRATION_PLAN.md](./TEST_MODE_MIGRATION_PLAN.md) for implementation.

## What is `test_mode_filter`?

A macro that limits data to a trailing date window when `test_mode: true` is passed via `--vars`.

**Location**: `macros/incremental/test_mode_filter.sql`

**Behavior**:
- `test_mode: false` → Returns `1=1` (no filtering)
- `test_mode: true` → Filters to last 14 days (or custom `test_start_date`/`test_end_date`)

---

## Current Usage

**Used in RAW layer views (external data sources)**:
- `raw_ethereum_blocks.sql`, `raw_ethereum_events.sql`, `raw_ethereum_transactions.sql`, `raw_ethereum_traces.sql`
- `raw_kaia_blocks.sql`, `raw_kaia_events.sql`, `raw_kaia_transactions.sql`, `raw_kaia_traces.sql`
- `raw_abstract_blocks.sql`, `raw_abstract_events.sql`, `raw_abstract_transactions.sql`
- `raw_coingecko_*.sql` (5 files)

**NOT used in incremental macros** (Bronze/Silver/Gold filtering):
- `build_date_cte_filter.sql`
- `build_date_pred_filter.sql`
- `build_chain_date_cte_filter.sql`
- `build_chain_date_pred_filter.sql`
- `build_chain_event_date_cte_filter.sql`
- `build_chain_event_date_pred_filter.sql`
- `build_hash_based_filter.sql`

---

## The Problem

If someone runs without `test_mode: true`, the incremental macros use `sysdate()` with `lookback_days` (default 3). This is fine for production.

But if `test_mode: true` is set:
1. RAW views filter to test window (e.g., last 14 days)
2. Bronze/Silver/Gold incremental filters still use `sysdate() - 3 days`
3. **Mismatch**: Incremental may scan more target data than source provides

---

## Goal

Make `test_mode` **fully safe** by having incremental macros respect it:

1. When `test_mode: true`, incremental filters should align with test window
2. Predicates (target scans) should respect test date range
3. CTE filters (source selection) should respect test date range
4. Avoid scanning production data when testing with limited source data

---

## Key Variables (from `dbt_project.yml`)

```yaml
vars:
  test_mode: false           # Enable test mode
  test_start_date: null      # Custom start (null = 14 days ago)
  test_end_date: null        # Custom end (null = today)
  lookback_days: 3           # Incremental lookback
```

---

## Related Files

- `macros/incremental/test_mode_filter.sql` - The filter macro
- `macros/incremental/build_date_*.sql` - Date-based incremental filters
- `macros/incremental/build_chain_*.sql` - Chain-aware incremental filters
- `macros/warehouse/dynamic_warehouse_prehook.sql` - Already respects test_mode (uses small warehouse)
