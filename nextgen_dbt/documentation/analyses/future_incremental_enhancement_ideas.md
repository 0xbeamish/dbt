# Future Incremental Enhancement: Late-Arriving Data Detection -- 📋 PENDING (all phases)

This document analyzes the feasibility of enhancing incremental processing to capture late-arriving data by leveraging source provider metadata timestamps.

## Problem Statement

Current incremental processing filters on `block_date` (or `block_timestamp`), which works well for normal operations but misses:

1. **Late-arriving data**: Data with old `block_date` that arrives in source systems after our lookback window
2. **Upstream corrections**: Data that providers fix/backfill outside our lookback window

**Example (Dune incident Jan 2025):**
> Data was stale from January 28th—this has been fixed. You may need to re-ingest for that period (Jan 28 – Feb 3).

With a 3-day `block_date` lookback, we would miss Jan 28-31 data when running on Feb 4.

---

## Current Architecture

### Timestamp Columns

| Column | Set When | Updated on Merge | Purpose |
|--------|----------|------------------|---------|
| `block_date` | From blockchain | N/A (immutable) | When event occurred on-chain |
| `ingested_at` | First insert to our system | **No** (merge_exclude) | When row first entered our tables |
| `updated_at` | Every run | **Yes** | When row was last touched by us |

### Current Filter Logic

```sql
-- RAW layer (e.g., raw_ethereum_events.sql)
where block_timestamp >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
```

**Limitation**: If source has data with `block_timestamp = 20 days ago` but just added it today, our filter excludes it.

---

## Provider Metadata Availability

### Flipside

**Available columns** (not currently selected):
- `inserted_timestamp` - When Flipside first ingested the row
- `modified_timestamp` - When Flipside last modified the row

**Location**: All `ethereum_flipside.core.*` tables

**Current state**: Columns exist but are excluded from our SELECT statements. Referenced in comments only:
```sql
-- bronze_ethereum_blocks.sql:114
--   - inserted_timestamp, modified_timestamp (source system tracking, not block content)
```

### Goldsky (via Snowpipe)

**Available columns** (partially selected):
- `filename` - Snowpipe source file name
- `_load_timestamp_utc` - When Snowpipe loaded the file

**Location**: Landing tables (`PROD_LANDING.raw_*_parquet`)

**Current state**: Selected in some RAW models but not used for filtering:
```sql
-- raw_plasma_blocks.sql:64-65
filename as filename_snowpipe,
_load_timestamp_utc as load_timestamp_utc_snowpipe,
```

**Inconsistency**: Plasma models have Snowpipe metadata, but Abstract models are missing it in events/transactions.

### Dune

**Available columns**: None identified

**Current state**: No source insertion metadata available. Would need to request from Dune or implement workaround.

---

## Proposed Solution

### A. Expand Selection to Capture Source Metadata

#### Flipside RAW Models

**Files to modify:**
- `models/chains/evm/ethereum/flipside/raw/raw_ethereum_events.sql`
- `models/chains/evm/ethereum/flipside/raw/raw_ethereum_blocks.sql`
- `models/chains/evm/ethereum/flipside/raw/raw_ethereum_transactions.sql`
- `models/chains/evm/ethereum/flipside/raw/raw_ethereum_traces.sql`
- (Same pattern for BSC, Avalanche, Optimism, etc.)

**Updated SELECT statement:**
```sql
select
    block_number::number(38,0) as block_number,
    block_timestamp::timestamp_ntz(9) as block_timestamp,
    -- ... existing columns ...

    -- NEW: Source provider metadata
    inserted_timestamp::timestamp_ntz as source_inserted_at,
    modified_timestamp::timestamp_ntz as source_modified_at,

    -- Existing audit timestamps
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from {{ source("ETHEREUM_FLIPSIDE", "fact_event_logs") }}
```

**Schema changes:**
- Add `source_inserted_at TIMESTAMP_NTZ` to RAW tables
- Add `source_modified_at TIMESTAMP_NTZ` to RAW tables
- Propagate through Bronze → Silver → Gold → Core layers

#### Goldsky RAW Models

**Files to modify (add missing Snowpipe metadata):**
- `models/chains/evm/abstract/goldsky/raw/raw_abstract_events.sql`
- `models/chains/evm/abstract/goldsky/raw/raw_abstract_transactions.sql`
- `models/chains/evm/hyperevm/goldsky/raw/raw_hyperevm_*.sql`

**Updated SELECT statement:**
```sql
with source_data as (
    select
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        -- ... existing columns ...

        -- NEW: Snowpipe metadata (already available in landing table)
        filename as filename_snowpipe,
        _load_timestamp_utc as load_timestamp_utc_snowpipe,

        -- Existing audit timestamps
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING", "raw_abstract_logs_parquet") }}
)
```

#### Dune RAW Models

**Status**: No source metadata available

**Options:**
1. **Request from Dune**: Ask if they can add `_inserted_at` column to their Snowflake shares
2. **Workaround**: Use our `ingested_at` timestamp (less accurate but captures first-seen in our system)
3. **Accept limitation**: Document that Dune chains require manual intervention for late arrivals

---

### B. Implement Enhanced Incremental Filtering

#### Option B1: OR-based Filter (Simple)

**Macro modification** (`build_date_cte_filter`):
```sql
{% macro build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=none,
    source_inserted_column=none,
    source_inserted_lookback_days=1
) %}
    {%- if lookback_days is none -%}
        1=1
    {%- elif source_inserted_column is not none -%}
        -- Catch recent blockchain activity
        {{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
        -- OR catch recently-inserted data regardless of block age
        OR {{ source_inserted_column }} >= dateadd(day, -{{ source_inserted_lookback_days }}, sysdate())
    {%- else -%}
        {{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {%- endif -%}
{% endmacro %}
```

**Usage:**
```sql
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days,
    source_inserted_column='inserted_timestamp',
    source_inserted_lookback_days=1
) }}
```

**Generated SQL:**
```sql
where block_timestamp >= dateadd(day, -3, sysdate()::date)
   OR inserted_timestamp >= dateadd(day, -1, sysdate())
```

#### Option B2: UNION-based Filter (Performance Optimized)

If `OR` defeats partition pruning, use UNION approach:

```sql
-- Recent blockchain activity (partition-pruned)
select * from source
where block_timestamp >= dateadd(day, -3, sysdate()::date)

UNION ALL

-- Recently-inserted data (may scan more)
select * from source
where inserted_timestamp >= dateadd(day, -1, sysdate())
  and block_timestamp < dateadd(day, -3, sysdate()::date)  -- Exclude overlap
```

#### Option B3: Two-Pass Approach

Run normal incremental, then run a separate "late arrivals" job:

```sql
-- Normal daily run
dbt run --select raw_ethereum_events

-- Weekly late-arrivals sweep (separate job)
dbt run --select raw_ethereum_events --vars '{"late_arrival_mode": true}'
```

---

### C. Propagate Through Pipeline

Once source metadata is captured at RAW, it flows through:

```
RAW (source_inserted_at)
  → Bronze (carry forward)
    → Silver (carry forward)
      → Gold (carry forward)
        → fact_evm_events (carry forward)
          → fact_evm_decoded_events (use for filtering)
```

**Key consideration**: Each layer needs to:
1. SELECT the column
2. NOT include it in `merge_exclude_columns` (so it updates when source updates)
3. Use it in incremental filter (optional, only if that layer should catch late arrivals)

---

## Risks and Mitigations

### Risk 1: Performance Degradation

**Risk**: `OR inserted_timestamp >= ...` may prevent partition pruning on `block_date`, causing full table scans.

**Mitigation**:
- Use UNION approach instead of OR
- Set short `source_inserted_lookback_days` (1 day)
- Monitor query performance after rollout
- Consider separate "late arrivals" job instead of inline filter

### Risk 2: Duplicate Processing

**Risk**: Same row processed multiple times if it appears in both `block_date` window and `inserted_timestamp` window.

**Mitigation**:
- Hash-based filtering already handles this (rows with unchanged hash are skipped)
- UNION approach with exclusion clause prevents duplicates at source

### Risk 3: Provider Inconsistency

**Risk**: Different providers have different metadata availability:
- Flipside: `inserted_timestamp`, `modified_timestamp`
- Goldsky: `_load_timestamp_utc`
- Dune: Nothing

**Mitigation**:
- Abstract the column names behind a macro/config
- Document provider-specific limitations
- Fall back to `ingested_at` for providers without source metadata

### Risk 4: Schema Migration Complexity

**Risk**: Adding new columns to all layers requires coordinated deployment.

**Mitigation**:
- Use `ALTER TABLE ADD COLUMN` before code deployment
- Make new columns nullable with defaults
- Roll out layer-by-layer (RAW first, then Bronze, etc.)

### Risk 5: Increased Storage

**Risk**: Two additional timestamp columns per row across all tables.

**Mitigation**:
- Timestamps are small (8 bytes each)
- Storage cost is minimal compared to data value
- Consider only adding to RAW/Bronze (not propagating to all layers)

---

## Implementation Phases

### Phase 1: Audit and Document (Low Risk)
- [ ] Query each provider source to confirm metadata column availability
- [ ] Document exact column names and types per provider
- [ ] Identify all RAW models that need updates

### Phase 2: Add Columns to RAW (Medium Risk)
- [ ] Update Flipside RAW models to select `inserted_timestamp`, `modified_timestamp`
- [ ] Update Goldsky RAW models to consistently include Snowpipe metadata
- [ ] Run `ALTER TABLE ADD COLUMN` on existing RAW tables
- [ ] Deploy updated RAW models
- [ ] Verify columns are populated

### Phase 3: Propagate to Bronze (Medium Risk)
- [ ] Update Bronze models to carry forward source metadata
- [ ] Run `ALTER TABLE ADD COLUMN` on Bronze tables
- [ ] Deploy and verify

### Phase 4: Implement Filtered Incremental (Higher Risk)
- [ ] Create new macro variant or extend existing `build_date_cte_filter`
- [ ] Test performance impact in dev
- [ ] Roll out to one chain first (e.g., Ethereum)
- [ ] Monitor for issues
- [ ] Roll out to remaining chains

### Phase 5: Propagate to Core Models (Lower Priority)
- [ ] Decide if decoded_events needs source metadata for filtering
- [ ] If yes, propagate through Silver → Gold → Core
- [ ] Update decoded_events incremental filter

---

## Decision Points

1. **Should we propagate source metadata all the way to decoded_events?**
   - Pro: Enables filtering at any layer
   - Con: Schema changes across entire pipeline

2. **Which filtering approach?**
   - OR-based: Simple but may hurt performance
   - UNION-based: Better performance but more complex
   - Two-pass: Cleanest separation but requires separate job

3. **What to do about Dune?**
   - Request metadata columns from Dune
   - Accept limitation and document manual intervention requirement
   - Use our `ingested_at` as proxy (less accurate)

4. **Should `source_inserted_lookback_days` be configurable?**
   - Global default (1 day) with per-model override
   - Or fixed value to keep it simple

---

## Appendix: Provider Column Reference

### Flipside Tables

| Table | Metadata Columns |
|-------|------------------|
| `ethereum_flipside.core.fact_event_logs` | `inserted_timestamp`, `modified_timestamp` |
| `ethereum_flipside.core.fact_transactions` | `inserted_timestamp`, `modified_timestamp` |
| `ethereum_flipside.core.fact_traces` | `inserted_timestamp`, `modified_timestamp` |
| `ethereum_flipside.core.fact_blocks` | `inserted_timestamp`, `modified_timestamp` |

### Goldsky Landing Tables

| Table | Metadata Columns |
|-------|------------------|
| `PROD_LANDING.raw_*_parquet` | `filename`, `_load_timestamp_utc` (Snowpipe) |

### Dune Tables

| Table | Metadata Columns |
|-------|------------------|
| `kaia.logs` | None identified |
| `kaia.transactions` | None identified |
| `kaia.blocks` | None identified |
| `kaia.traces` | None identified |

---

## References

- `documentation/analyses/RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md` - Previous analysis of audit timestamps
- `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql:114` - Comment about Flipside metadata
- `models/chains/evm/plasma/goldsky/raw/raw_plasma_blocks.sql:64-65` - Snowpipe metadata example
