# Raw Layer Hashing, Precision, and Audit Timestamp Analysis

**Date:** 2026-01-22
**Reviewer:** Staff Analytics Engineer
**Scope:** NextGen DBT - Raw layer incremental strategy, hash precision analysis, audit timestamps

---

## Executive Summary

This analysis evaluates three critical aspects of the NextGen DBT architecture:

1. **Hashing Column Selection**: Identifies potential floating-point precision issues that could cause spurious reprocessing
2. **Raw Layer Hash Filtering**: Assesses whether central hash filtering macros should be introduced at the raw layer
3. **Audit Timestamp Metadata**: Reviews current state and recommends improvements for `ingested_at`/`updated_at` patterns

**Overall Assessment:** The architecture is sound, but requires targeted fixes to prevent over-processing in production at scale.

---

## 1. Hashing Column Selection Analysis

### 1.1 Current Hash Computation Pattern

All models use the same pattern for hash computation:
```sql
md5(concat_ws('|', col1::varchar, col2::varchar, ...))
```

**Design Principle (Correctly Implemented):**
- Hash only mutable/correctable fields
- Exclude immutable blockchain data (block_hash, timestamps, merkle roots)
- Exclude unique keys and computed fields
- Exclude metadata columns (`ingested_at`, `updated_at`)

### 1.2 Precision Risk Analysis

#### ~~HIGH RISK: Float-to-Varchar Price Conversion~~ (RESOLVED)

> **Status:** Fixed. Both `fact_evm_token_transfers` and `fact_evm_native_transfers` now use `{{ normalize_numeric_for_hash() }}` for price fields. The macro `macros/helpers/normalize_numeric_for_hash.sql` exists in the codebase.

**Note:** The three-tier token transfer pipeline (`fact_evm_standardized_token_transfers` / `fact_evm_classified_token_transfers` / `fact_evm_enriched_token_transfers`) described below has been **consolidated into a single model**: `fact_evm_token_transfers.sql`. The hash computation now lives in the final CTE of that unified model.

**Original problem (now fixed):**
- `price::varchar` conversion could produce inconsistent float representations
- Scientific notation for very small prices: `0.00000012345` vs `1.2345e-7`

**Current hash in `fact_evm_token_transfers`:**
```sql
md5(concat_ws('|',
    st.upstream_source_row_hash,
    st.from_address,
    st.to_address,
    coalesce(st.amount_raw::varchar, ''),
    {{ normalize_numeric_for_hash('p.price', precision=18) }},
    coalesce(coalesce(c.enforced_token_decimals, p.decimals)::varchar, ''),
    coalesce(p.symbol, '')
)) as source_row_hash
```

**`fact_evm_native_transfers` also uses the fix:**
```sql
{{ normalize_numeric_for_hash('np.price', precision=18) }},
{{ normalize_numeric_for_hash('nt.fallback_price', precision=18) }}
```

#### MEDIUM RISK: Large Integer Amount Hashing

**File:** `models/core/evm/fact_evm_token_transfers.sql` (was `fact_evm_standardized_token_transfers.sql`, now consolidated)
```sql
coalesce(amount_raw::varchar, ''),
```

**Analysis:**
- `amount_raw` is `NUMBER` type (arbitrary precision in Snowflake)
- Blockchain amounts can be 256-bit integers (10^77 magnitude)
- Snowflake `NUMBER` preserves full precision for integers
- `::varchar` conversion for large integers is deterministic in Snowflake

**Verdict:** LOW RISK - Snowflake `NUMBER` to `VARCHAR` is stable for integers.

#### LOW RISK: Gas and Fee Fields

**File:** `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql:126-133`
```sql
coalesce(rb.tx_count::varchar, ''),
coalesce(rb.gas_used::varchar, ''),
coalesce(rb.gas_limit::varchar, ''),
coalesce(rb.size::varchar, ''),
coalesce(rb.base_fee_per_gas::varchar, ''),
```

**Analysis:**
- All fields are `NUMBER(38,0)` from raw layer casting
- No floating-point conversion involved
- Deterministic varchar representation

**Verdict:** SAFE - Integer-only fields with explicit precision.

### 1.3 ~~Recommended Fixes~~ Implementation Status

#### Fix 1: Normalize Price Fields Before Hashing (DONE)

The `normalize_numeric_for_hash` macro exists at `macros/helpers/normalize_numeric_for_hash.sql` and is actively used by both `fact_evm_token_transfers` and `fact_evm_native_transfers`.

```sql
-- macros/helpers/normalize_numeric_for_hash.sql
{% macro normalize_numeric_for_hash(column, precision=18) %}
{#-
    Normalizes numeric values to deterministic varchar for hashing.

    Handles:
    - Float precision issues (rounds to specified precision)
    - Scientific notation (converts to fixed decimal)
    - NULL handling (returns empty string)

    Args:
        column: Column name or expression
        precision: Number of decimal places (default: 18 for crypto precision)

    Returns:
        Deterministic varchar representation suitable for hashing
-#}
coalesce(
    to_char(
        round({{ column }}::number(38, {{ precision }}), {{ precision }}),
        'FM999999999999999999999999999999999999990' || '.' || repeat('0', {{ precision }})
    ),
    ''
)
{% endmacro %}
```

**Usage in `fact_evm_enriched_token_transfers.sql`:**
```sql
-- BEFORE (risky)
coalesce(p.price::varchar, '')

-- AFTER (deterministic)
{{ normalize_numeric_for_hash('p.price', precision=18) }}
```

#### Fix 2: Update Affected Models (DONE)

**Models updated:**

| Model | Status | Notes |
|-------|--------|-------|
| `fact_evm_token_transfers.sql` | Done | Consolidated model (was `fact_evm_enriched_token_transfers.sql`) |
| `fact_evm_native_transfers.sql` | Done | Both `np.price` and `nt.fallback_price` use the macro |

#### Fix 3: Add Hash Stability Test

Create a test that validates hash determinism:

```sql
-- tests/core/evm/test_hash_stability.sql
-- Run twice on same data, hashes should be identical
with sample_data as (
    select transaction_hash, event_index, artemis_chain_id, source_row_hash
    from {{ ref('fact_evm_enriched_token_transfers') }}
    where block_date = current_date - 1
    limit 1000
),
recomputed as (
    select
        ct.transaction_hash,
        ct.event_index,
        ct.artemis_chain_id,
        md5(concat_ws('|',
            ct.source_row_hash,
            {{ normalize_numeric_for_hash('p.price', 18) }},
            coalesce(p.decimals::varchar, ''),
            coalesce(p.symbol::varchar, '')
        )) as recomputed_hash
    from {{ ref('fact_evm_classified_token_transfers') }} ct
    left join {{ ref('daily_token_prices_by_chain') }} p
        on ct.block_date = p.date
        and lower(ct.contract_address) = lower(p.contract_address)
        and ct.artemis_chain_id = p.artemis_chain_id
    where ct.block_date = current_date - 1
),
mismatches as (
    select s.*, r.recomputed_hash
    from sample_data s
    join recomputed r using (transaction_hash, event_index, artemis_chain_id)
    where s.source_row_hash != r.recomputed_hash
)
select * from mismatches
```

---

## 2. Raw Layer Hash Filtering Analysis

### 2.1 Current Architecture

**Layer-by-Layer Filtering:**

| Layer | Date Filter | Hash Filter | Example |
|-------|-------------|-------------|---------|
| **Raw** | YES | NO | `build_date_cte_filter()` only |
| **Bronze** | YES | YES | `build_date_cte_filter()` + `build_hash_based_filter()` |
| **Silver** | YES | YES | Inherited from Bronze |
| **Gold** | YES | YES | Inherited from upstream |

**Raw Layer Pattern (Current):**
```sql
-- raw_ethereum_blocks.sql
select ...
from {{ source("ETHEREUM_FLIPSIDE", "fact_blocks") }}
where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
```

### 2.2 Assessment: Should Raw Have Hash Filtering?

#### Arguments AGAINST Hash Filtering at Raw:

1. **Raw is a Pass-Through Layer**
   - Purpose: Type enforcement and schema contract, not transformation
   - No enrichment or computed fields = nothing to hash against
   - External sources are the system of record

2. **Source Systems Have Their Own Guarantees**
   - Flipside: Immutable blockchain data, no corrections expected
   - Goldsky/Snowpipe: Parquet files are immutable
   - Hash filtering adds overhead without benefit

3. **Architectural Clarity**
   - Clear separation: Raw = ingest, Bronze = transform
   - Hash computation belongs with transformation logic
   - Mixing concerns creates maintenance burden

4. **Performance**
   - Hash computation on raw data is wasted work
   - Bronze already filters, no duplicate benefit

#### Arguments FOR Hash Filtering at Raw:

1. **Source Corrections**
   - Flipside occasionally corrects historical data
   - Without hash filtering, corrections would be missed
   - Counter: Bronze layer catches these via upstream hash

2. **Idempotency**
   - Hash filter ensures exact same data produces exact same output
   - Counter: Date filter + merge strategy already provides this

### 2.3 Recommendation: Maintain Current Design (No Hash at Raw)

**Rationale:**
- Raw layer should remain minimal (type casting only)
- Hash filtering belongs at Bronze where transformation occurs
- Source corrections are rare and caught at Bronze
- Adding hash at Raw would complicate debugging without clear benefit

**Alternative for Source Correction Visibility:**
If source correction tracking is needed, add to Bronze layer:

```sql
-- In bronze_ethereum_blocks.sql (already exists)
'flipside' as source_system,
current_timestamp::timestamp_ntz as ingested_at,
current_timestamp::timestamp_ntz as updated_at,
-- NEW: Add source-level tracking
rb.inserted_timestamp as source_inserted_at,  -- When Flipside first saw it
rb.modified_timestamp as source_modified_at   -- When Flipside last modified
```

This preserves the clean Raw layer while enabling source correction visibility at Bronze.

---

## 3. Audit Timestamp Metadata Analysis

### 3.1 Current State

**Bronze Layer (Implemented):**
```sql
-- bronze_ethereum_blocks.sql:95-97
'flipside' as source_system,
current_timestamp::timestamp_ntz as ingested_at,
current_timestamp::timestamp_ntz as updated_at,

-- Config (line 11)
merge_exclude_columns=["block_number", "ingested_at"],
```

**Behavior:**
- `ingested_at`: First time row was inserted (preserved on merge)
- `updated_at`: Last time row was processed (updated on merge)

**Raw Layer (NOT Implemented):**
- No `ingested_at` or `updated_at` columns
- No visibility into when data first arrived at Raw
- Reliance on source timestamps (if available)

### 3.2 Gap Analysis

| Layer | `ingested_at` | `updated_at` | Source Metadata |
|-------|---------------|--------------|-----------------|
| **Raw** | MISSING | MISSING | Partial (Goldsky has Snowpipe metadata) |
| **Bronze** | ✅ Implemented | ✅ Implemented | `source_system` |
| **Silver** | Inherited | Inherited | Inherited |
| **Gold** | Inherited | Inherited | Inherited |

**Goldsky Raw (Has Source Metadata):**
```sql
-- raw_plasma_blocks.sql:63-64
filename as filename_snowpipe,
_load_timestamp_utc as load_timestamp_utc_snowpipe
```

**Flipside/Dune Raw (Missing Source Metadata):**
```sql
-- raw_ethereum_blocks.sql
-- No ingestion timestamp fields
```

### 3.3 Recommendation: Add Raw Layer Audit Timestamps

**Proposed Pattern (matches Bronze layer convention):**

```sql
-- raw_ethereum_blocks.sql (updated)
{% set lookback_days = get_lookback_days() %}

{{ config(
    ...
    merge_exclude_columns=["block_number", "ingested_at"],  -- NEW: Preserve first ingestion time
) }}

select
    block_number::number(38,0) as block_number,
    ...
    -- NEW: Audit timestamps (same pattern as Bronze/Silver/Gold)
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("ETHEREUM_FLIPSIDE", "fact_blocks") }}
where {{ build_date_cte_filter(...) }}
```

**Behavior (matches Bronze):**
- `ingested_at`: First time row was inserted (preserved on merge via `merge_exclude_columns`)
- `updated_at`: Last time row was processed (updated on every merge)

**Benefits:**
1. **Debugging**: Know exactly when data first arrived at Raw
2. **Late-Arriving Data Detection**: Compare `ingested_at` to `block_timestamp`
3. **Audit Trail**: Complete lineage from source to output
4. **Consistency**: Same `ingested_at`/`updated_at` pattern across ALL layers (Raw, Bronze, Silver, Gold)

**Implementation Checklist:**

| Source | Chain | Files | Priority |
|--------|-------|-------|----------|
| Goldsky | Plasma | raw_plasma_blocks/transactions/traces/events | P2 (already has Snowpipe metadata) |
| Goldsky | Abstract | raw_abstract_blocks/transactions/traces/events | P2 |
| Dune | Kaia | raw_kaia_blocks/transactions/traces/events | P1 |
| Flipside | Ethereum | raw_ethereum_blocks/transactions/traces/events/genesis | P1 |

**Config Updates Required:**
- Add `merge_exclude_columns=["<unique_key>", "ingested_at"]` to all Raw models
- Ensure unique_key is also excluded (prevents spurious updates)
- `updated_at` is NOT excluded (updates on every merge)

### 3.4 Schema Impact

**New Columns at Raw Layer:**

| Column | Type | Merge Behavior | Purpose |
|--------|------|----------------|---------|
| `ingested_at` | `timestamp_ntz` | EXCLUDED (preserved) | First ingestion time |
| `updated_at` | `timestamp_ntz` | UPDATED (on merge) | Last processed time |

**Downstream Impact:**
- Bronze/Silver/Gold: No changes needed (they have their own `ingested_at`/`updated_at`)
- Observability: Can add Raw `ingested_at` to monitoring queries for source latency tracking
- Backward Compatible: New columns don't break existing queries

---

## 4. Implementation Priority Matrix

| Priority | Issue | Impact | Effort | Files Affected |
|----------|-------|--------|--------|----------------|
| **P0** | Float precision in price hashing | Over-processing ~1-5% per run | Low | 2 models + 1 new macro |
| **P1** | Missing `ingested_at`/`updated_at` (Flipside/Dune) | Debugging blind spots | Medium | 9 raw models |
| **P2** | Missing `ingested_at`/`updated_at` (Goldsky) | Minor (has Snowpipe metadata) | Low | 8 raw models |
| **P3** | Hash stability tests | Prevent regression | Low | 1 new test |

---

## 5. Execution Plan

### Week 1: P0 - Price Hash Precision Fix

**Day 1-2:**
1. Create `macros/helpers/normalize_numeric_for_hash.sql`
2. Update `fact_evm_enriched_token_transfers.sql` (line 153)
3. Update `fact_evm_native_transfers.sql` (lines 324-325)

**Day 3:**
4. Run incremental build on dev to verify no behavior change for integer columns
5. Validate hash determinism with sample query

**Day 4-5:**
6. Deploy to staging, monitor for unexpected hash changes
7. Document precision thresholds in CLAUDE.md

### Week 2: P1 - Raw Layer Audit Timestamps

**Day 1-2:**
1. Update Flipside raw models (5 files) - add `ingested_at` and `updated_at`:
   - `raw_ethereum_blocks.sql`
   - `raw_ethereum_transactions.sql`
   - `raw_ethereum_events.sql`
   - `raw_ethereum_traces.sql`
   - `raw_ethereum_genesis_transactions.sql`

**Day 3:**
2. Update Dune raw models (4 files) - add `ingested_at` and `updated_at`:
   - `raw_kaia_blocks.sql`
   - `raw_kaia_transactions.sql`
   - `raw_kaia_events.sql`
   - `raw_kaia_traces.sql`

**Day 4:**
3. Update Goldsky raw models (8 files) - add `ingested_at` and `updated_at` alongside existing Snowpipe metadata

**Day 5:**
4. Run full refresh on one chain (Kaia - smallest) to validate
5. Run incremental to verify `ingested_at` is preserved and `updated_at` is updated

---

## 6. Appendix: Hash Column Analysis by Model

### Bronze Layer Hash Columns

**bronze_ethereum_blocks.sql (lines 117-138):**
```
INCLUDED (mutable):
- tx_count, gas_used, gas_limit, size
- miner (address)
- base_fee_per_gas, blob_gas_used, excess_blob_gas
- builder_name, builder_censors, builder_entity, builder_category

EXCLUDED (immutable):
- block_number, block_hash, block_timestamp, network
- mix_hash, extra_data, parent_hash, difficulty
- sha3_uncles, uncle_blocks, nonce
- receipts_root, state_root, transactions_root, logs_bloom
- parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash

EXCLUDED (metadata):
- ingested_at, updated_at, source_system, source_row_hash
- fact_blocks_id, inserted_timestamp, modified_timestamp
- block_date (computed)
```

### Core Layer Hash Columns

**fact_evm_token_transfers.sql (consolidated model, final CTE):**
```
INCLUDED:
- upstream_source_row_hash (from decoded_events)
- from_address, to_address (lowercase)
- amount_raw (NUMBER - safe)
- price (FLOAT - now uses normalize_numeric_for_hash)
- enforced_token_decimals / decimals (INTEGER - safe)
- symbol (VARCHAR - safe)

RISK: None after normalize_numeric_for_hash fix
```

> **Note:** The three-model pipeline (`standardized` / `classified` / `enriched`) has been consolidated into a single `fact_evm_token_transfers.sql`. All hash computation happens in one place.

---

## 7. References

- `build_hash_based_filter.sql` - Hash filter macro implementation
- `bronze_ethereum_blocks.sql` - Reference bronze implementation

### Test Files
- `tests/core/evm/test_normalize_numeric_for_hash.sql` - Macro validation (synthetic data) -- EXISTS
- `tests/core/evm/test_hash_stability_with_normalization.sql` - Hash stability comparison -- EXISTS
- `tests/core/evm/test_native_transfers_hash_determinism.sql` - Regression test on real data -- EXISTS
- ~~`tests/core/evm/test_enriched_token_transfers_hash_determinism.sql`~~ - Does not exist (model was consolidated into `fact_evm_token_transfers`)

> **Note:** `RAW_INGESTION_TIMESTAMP_GUIDE.md` and `NEXTGEN_DBT_SYSTEM_REVIEW.md` referenced in the original document could not be found in the codebase.

---

*End of Analysis*
