# CoinGecko Models: Macro Migration Plan

## Migration Status: PARTIALLY COMPLETE

**Last Updated**: 2025-01-20

### Completed Items ✅
- [x] Phase 1: RAW `circulating_supply` updated to use `get_lookback_days()`
- [x] Phase 2-4: Added `incremental_predicates` to all BRONZE/SILVER/GOLD models
- [x] Phase 2-4: Added full refresh protection (`tags` + `full_refresh=var(...)`) to all layers
- [x] Fixed critical bug: Removed `lookback_days: 3` default from `dbt_project.yml` that was overriding `get_lookback_days()` macro logic
- [x] Added debug logging to `get_lookback_days()` macro for troubleshooting

### Outstanding Items ⚠️

> **FUTURE WORK: CoinGecko-Specific Macro Patterns**
>
> The CoinGecko models use incremental patterns that differ from core chain models and cannot be directly replaced with `build_date_cte_filter()`:
>
> **Pattern 1: Latest Extraction Filter**
> ```sql
> -- CoinGecko pattern (processes only latest extraction)
> where r.extraction_date = (select max(extraction_date) from max_extraction)
>
> -- Core chain pattern (lookback window) - NOT applicable here
> where {{ build_date_cte_filter(date_column='extraction_date', lookback_days=lookback_days) }}
> ```
>
> **Pattern 2: Deduplication Anti-Join**
> ```sql
> {% if is_incremental() %}
>     and (coingecko_id, date) not in (
>         select coingecko_id, date from {{ this }}
>     )
> {% endif %}
> ```
> This pattern excludes already-processed rows. While technically redundant with `incremental_strategy="merge"`, it may improve performance by reducing MERGE candidates.
>
> **Potential Future Macros**:
> ```sql
> -- 1. Filter to latest extraction only
> {% macro build_latest_extraction_filter(ref_model, date_column='extraction_date') %}
>
> -- 2. Efficient dedup filter using NOT EXISTS (faster than NOT IN)
> {% macro build_dedup_exclusion_filter(key_columns) %}
> ```
>
> **Decision**: Leave current patterns as-is. They work correctly and are well-documented. Creating CoinGecko-specific macros would add complexity without significant benefit at this time.

---

## Overview

This plan standardizes all CoinGecko token prices models to use the latest macro best practices, ensuring consistency across RAW/BRONZE/SILVER/GOLD layers.

## Original Issues (Pre-Migration)

### 1. Inconsistent `lookback_days` Configuration
| Layer | Original Pattern | Status |
|-------|------------------|--------|
| RAW (4 models) | `get_lookback_days()` | ✅ Was correct |
| RAW (circulating_supply) | `var('lookback_days', 3)` | ✅ FIXED |
| BRONZE (11 models) | `get_lookback_days()` declared but **never used** | ⚠️ Still not used in CTE filters |
| SILVER (2 models) | `get_lookback_days()` declared but **never used** | ⚠️ Still not used in CTE filters |
| GOLD (2 models) | `get_lookback_days()` declared but **never used** | ⚠️ Still not used in CTE filters |

### 2. Verbose Incremental Patterns
BRONZE/SILVER/GOLD use manual `{% if is_incremental() %}` wrappers instead of `build_date_cte_filter()`:
```sql
-- Current (verbose) - KEPT AS-IS (see Future Work above)
{% if is_incremental() %}
    where extraction_date > (select max(extraction_date) from {{ this }})
{% endif %}

-- Target (clean) - NOT APPLICABLE for CoinGecko patterns
where {{ build_date_cte_filter(date_column='extraction_date', lookback_days=lookback_days) }}
```

### 3. Missing Full Refresh Protection
- RAW: ✅ Was protected
- BRONZE/SILVER/GOLD: ✅ FIXED - Now protected

### 4. Missing `incremental_predicates`
- RAW: ✅ Was using `build_date_pred_filter()`
- BRONZE/SILVER/GOLD: ✅ FIXED - Now using predicates

---

## Completed Migration Details

### Phase 1: RAW Layer ✅ COMPLETE

**File**: `raw/raw_coingecko_token_circulating_supply.sql`

**Change**: Updated `lookback_days` from `var('lookback_days', 3)` to `get_lookback_days()`

```sql
-- Before
{% set lookback_days = var('lookback_days', 3) %}

-- After
{% set lookback_days = get_lookback_days() %}
```

---

### Phase 2: BRONZE Layer ✅ PARTIALLY COMPLETE

**Completed for all 10 incremental models**:
1. ✅ Added `incremental_predicates` to config
2. ✅ Added `tags=["protect_from_full_refresh"]` and `full_refresh=var(...)`

**Not changed** (see Future Work):
3. ❌ Did NOT replace `{% if is_incremental() %}` wrapper with `build_date_cte_filter()` - patterns differ
4. ❌ `lookback_days` variable still not used in CTE filters - patterns differ

**Models updated**:
- `bronze_coingecko_historical_prices`
- `bronze_coingecko_historical_market_caps`
- `bronze_coingecko_historical_volumes`
- `bronze_coingecko_token_circulating_supply`
- `bronze_coingecko_latest_metrics`
- `bronze_coingecko_latest_metrics_deduplicated`
- `bronze_coingecko_historical_metrics`
- `bronze_coingecko_prices_today`
- `bronze_coingecko_prices_yesterday`
- `bronze_coingecko_historical_metrics_date_adjusted`

**Skipped**: `bronze_coingecko_latest_metrics_deduplicated_v2` (materialized as `table`, not incremental)

---

### Phase 3: SILVER Layer ✅ PARTIALLY COMPLETE

**Completed**:
1. ✅ Added `incremental_predicates` to config
2. ✅ Added full refresh protection

**Not changed**: CTE-level filtering patterns

**Models updated**:
- `silver_coingecko_token_unified`
- `silver_coingecko_token_unified_by_chain`

---

### Phase 4: GOLD Layer ✅ PARTIALLY COMPLETE

**Completed**:
1. ✅ Added `incremental_predicates` to config
2. ✅ Added full refresh protection

**Not changed**: CTE-level filtering patterns

**Models updated**:
- `daily_token_prices_by_id`
- `daily_token_prices_by_chain`

---

## Critical Bug Fix: dbt_project.yml Default

**Issue Discovered**: The `get_lookback_days()` macro was always returning `3` even on `--full-refresh` because `dbt_project.yml` had a global default:

```yaml
vars:
  lookback_days: 3  # This overrode the macro's none fallback!
```

**Fix Applied**: Removed the default from `dbt_project.yml`. The macro now correctly returns `none` on full refresh, which causes `build_date_cte_filter()` to return `1=1` (all data).

**Debug Logging Added**: `get_lookback_days()` now logs its decision for troubleshooting:
```
get_lookback_days() for MODEL: explicit_lookback=None, test_mode=False, flags.FULL_REFRESH=True
  → returning none (full refresh)
```

---

## Testing Commands

```bash
# Test single model with full refresh
dbt run --select raw_coingecko_token_circulating_supply --vars '{"allow_full_refresh_dimensions":true}' --full-refresh

# Test full pipeline
dbt run --select +daily_token_prices_by_chain --vars '{"allow_full_refresh_dimensions":true}' --full-refresh

# Test incremental run (default 3-day lookback)
dbt run --select +daily_token_prices_by_chain

# Test with custom lookback
dbt run --select +daily_token_prices_by_chain --vars '{"lookback_days": 7}'
```

---

## Summary of Changes

| Metric | Before | After |
|--------|--------|-------|
| Full refresh protection | RAW only | ✅ All layers |
| `incremental_predicates` | RAW only | ✅ All layers |
| `get_lookback_days()` consistency | Mixed | ✅ All use macro |
| `dbt_project.yml` default | Overriding macro | ✅ Removed |
| CTE-level filter macros | Legacy patterns | ⚠️ Future work |
| Dedup anti-join pattern | Legacy `NOT IN` | ⚠️ Future work |
