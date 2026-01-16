# Test Mode Migration Plan

> **Status**: COMPLETED - Migration executed on 2026-01-15

## Overview

Migrate from dual `test_mode_filter()` + `var('lookback_days')` pattern to unified `get_lookback_days()` helper.

**Goal**: Single source of truth for date bounds, eliminating predicate/CTE mismatch risk.

---

## New Architecture

### Before (Problematic)
```sql
{% set lookback_days = var('lookback_days', 3) %}

-- RAW layer uses test_mode_filter (14-day window when test_mode=true)
where {{ test_mode_filter() }}

-- Bronze/Silver use build_date_cte_filter (sysdate - lookback_days)
where {{ build_date_cte_filter('block_date', lookback_days) }}

-- MISMATCH: Different date windows cause data churn
```

### After (Safe)
```sql
{% set lookback_days = get_lookback_days() %}

-- ALL layers use the same lookback_days value
where {{ build_date_cte_filter('block_date', lookback_days) }}

-- lookback_days is consistent everywhere - no mismatch possible
```

---

## What `get_lookback_days()` Does

| Command | Result |
|---------|--------|
| `dbt run` | 3 days (production default) |
| `dbt run --vars '{"lookback_days": 7}'` | 7 days (explicit override) |
| `dbt run --vars '{"test_mode": true}'` | 14 days (test mode default) |
| `dbt run --vars '{"test_mode": true, "lookback_days": 5}'` | 5 days (explicit wins) |

**Priority**: Explicit `lookback_days` > `test_mode` default > production default

---

## Migration Steps

### Phase 1: Update Models (81 files)

**Change this pattern:**
```sql
{% set lookback_days = var('lookback_days', 3) %}
```

**To this:**
```sql
{% set lookback_days = get_lookback_days() %}
```

#### Files to Update

**RAW Layer (16 files)** - Also remove `test_mode_filter()` calls:
- `raw_ethereum_blocks.sql`, `raw_ethereum_events.sql`, `raw_ethereum_transactions.sql`, `raw_ethereum_traces.sql`
- `raw_kaia_blocks.sql`, `raw_kaia_events.sql`, `raw_kaia_transactions.sql`, `raw_kaia_traces.sql`
- `raw_abstract_blocks.sql`, `raw_abstract_events.sql`, `raw_abstract_transactions.sql`
- `raw_coingecko_metrics_snapshots.sql`, `raw_coingecko_token_prices.sql`, `raw_coingecko_token_volumes.sql`, `raw_coingecko_token_market_caps.sql`, `raw_coingecko_token_circulating_supply.sql`

**Bronze Layer (24 files)**:
- `bronze_ethereum_*.sql` (5 files)
- `bronze_kaia_*.sql` (4 files)
- `bronze_abstract_*.sql` (3 files)
- `bronze_coingecko_*.sql` (9 files)
- `bronze_chains_metadata.sql`
- `bronze_protocols.sql`
- `bronze_protocol_contracts.sql`

**Silver Layer (18 files)**:
- `silver_ethereum_*.sql` (4 files)
- `silver_kaia_*.sql` (4 files)
- `silver_abstract_*.sql` (3 files)
- `silver_coingecko_*.sql` (2 files)
- `silver_chains_metadata.sql`
- `silver_protocols.sql`
- `silver_protocol_contracts.sql`
- `silver_chain_contract_addresses_map.sql`

**Gold Layer (5 files)**:
- `gold_chains_metadata.sql`
- `gold_protocol_contracts.sql`
- `daily_token_prices_by_id.sql`
- `daily_token_prices_by_chain.sql`

**Core/Fact Layer (14 files)**:
- `fact_evm_events.sql`, `fact_evm_blocks.sql`, `fact_evm_transactions.sql`, `fact_evm_traces.sql`
- `fact_evm_decoded_events.sql`
- `fact_evm_transfers.sql`, `fact_evm_native_transfers.sql`
- `fact_evm_standardized_token_transfers.sql`, `fact_evm_enriched_token_transfers.sql`, `fact_evm_classified_token_transfers.sql`
- `fact_evm_address_credits.sql`, `fact_evm_address_debits.sql`
- `agg_evm_address_balances.sql`

**Macros (2 files)**:
- `build_evm_union_all_sql.sql`
- `build_date_pred_filter.sql` (update example in docstring)

### Phase 2: Remove test_mode_filter() Calls

Remove `and {{ test_mode_filter() }}` from these 16 RAW models:
- All files listed in RAW Layer above

**Before:**
```sql
{% endif %}
  and {{ test_mode_filter() }}
```

**After:**
```sql
{% endif %}
```

### Phase 3: Deprecate test_mode_filter Macro

Delete or mark as deprecated:
- `nextgen_dbt/macros/incremental/test_mode_filter.sql`

Option A: Delete entirely (clean break)
Option B: Keep with deprecation warning that logs at compile time

---

## Verification Checklist

After migration, verify:

1. **Compile check**: `dbt compile --select +fact_evm_events` succeeds
2. **Dry run test mode**: `dbt compile --select raw_ethereum_events --vars '{"test_mode": true}'` shows 14-day window
3. **Dry run explicit**: `dbt compile --select raw_ethereum_events --vars '{"lookback_days": 7}'` shows 7-day window
4. **No test_mode_filter references**: `grep -r "test_mode_filter" nextgen_dbt/models/` returns empty

---

## Rollout Strategy

**Recommended: Big Bang (All at Once)**

Since this is a safety fix and all changes are mechanical:
1. Make all changes in one PR
2. Test with `dbt compile` to verify no syntax errors
3. Run a test_mode build to verify alignment
4. Deploy

**Alternative: Phased Rollout**

If preferred, migrate by layer:
1. Phase 1a: RAW models (highest risk, fixes source filtering)
2. Phase 1b: Bronze models
3. Phase 1c: Silver/Gold models
4. Phase 1d: Core/Fact models
5. Phase 2: Remove test_mode_filter.sql

---

## Commands for Migration

```bash
# Find all files needing lookback_days update
grep -r "var('lookback_days'" nextgen_dbt/models/ --include="*.sql" -l

# Find all files with test_mode_filter to clean up
grep -r "test_mode_filter" nextgen_dbt/models/ --include="*.sql" -l

# Verify no test_mode_filter remains after cleanup
grep -r "test_mode_filter" nextgen_dbt/models/ --include="*.sql"

# Test compilation
dbt compile --select +fact_evm_events

# Test with test_mode
dbt compile --select raw_ethereum_events --vars '{"test_mode": true}'
```

---

## Risk Assessment

| Risk | Mitigation |
|------|------------|
| Missed file | grep verification commands above |
| Syntax error | dbt compile catches immediately |
| Wrong default | get_lookback_days() has same defaults (3 prod, 14 test) |
| Production impact | None - behavior identical when no vars passed |

**Net Risk: LOW** - This is a refactor for safety, not a behavior change.
