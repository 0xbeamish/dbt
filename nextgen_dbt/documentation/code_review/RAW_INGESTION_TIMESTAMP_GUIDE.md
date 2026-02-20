# RAW Layer Ingestion Timestamp Standardization

**Status:** Proposed
**Priority:** P2
**Scope:** All RAW models across all chains and sources
**Estimated Effort:** Medium (separate PR)

## Overview

This guide outlines the implementation plan for standardizing ingestion timestamps at the RAW layer across all data sources. Currently, only Bronze layer has `ingested_at` fields, but we need visibility into when data arrives at the RAW layer for debugging, auditing, and incremental optimization.

## Current State

**Status:** Partially implemented (2026-02). Goldsky RAW models now include `filename_snowpipe`, `load_timestamp_utc_snowpipe`, and `ingested_at` columns. Non-Goldsky sources (Dune, Flipside) remain without RAW-level timestamps.

| Source | Chain(s) | RAW Timestamp | Bronze Timestamp |
|--------|----------|---------------|------------------|
| Goldsky (Snowpipe) | Plasma, Abstract, + all Goldsky chains | `filename_snowpipe`, `load_timestamp_utc_snowpipe`, `ingested_at` | `ingested_at` |
| Dune | Kaia | None | `ingested_at` |
| Flipside | Ethereum | None | `ingested_at` |

## Proposed Changes

### 1. Goldsky Sources (Snowpipe)

Add Snowpipe-specific metadata columns to all Goldsky RAW models:

```sql
-- In RAW layer SELECT clause
parquet_raw:field1::type as field1,
parquet_raw:field2::type as field2,
-- ... other fields ...

-- Snowpipe metadata (available in landing table)
filename as filename_snowpipe,
_load_timestamp_utc as load_timestamp_utc_snowpipe,

-- System ingestion timestamp (when RAW model ran)
current_timestamp::timestamp_ntz as raw_ingested_at
```

**Fields:**
| Field | Source | Purpose |
|-------|--------|---------|
| `filename_snowpipe` | Snowpipe | Data lineage - which parquet file |
| `load_timestamp_utc_snowpipe` | Snowpipe | When Snowpipe loaded the file |
| `raw_ingested_at` | dbt | When RAW model processed the record |

### 2. Non-Snowpipe Sources (Dune, Flipside)

Add system ingestion timestamp to all non-Snowpipe RAW models:

```sql
-- In RAW layer SELECT clause
column1::type as column1,
column2::type as column2,
-- ... other fields ...

-- System ingestion timestamp (when RAW model ran)
current_timestamp::timestamp_ntz as raw_ingested_at
```

### 3. Incremental Configuration Updates

Update all RAW model configs to exclude `raw_ingested_at` from merge updates:

```sql
{{ config(
    materialized="incremental",
    unique_key=["block_number"],  -- or appropriate key
    incremental_strategy="merge",
    merge_exclude_columns=["raw_ingested_at"],  -- ADD THIS
    -- ... other config ...
) }}
```

**Rationale:** `raw_ingested_at` should reflect when the record was *first* ingested, not updated. Excluding from merge preserves the original timestamp.

### 4. Updated_at Pattern (Optional)

For models that need to track both initial ingestion and last update:

```sql
-- In SELECT clause
current_timestamp::timestamp_ntz as raw_ingested_at,
current_timestamp::timestamp_ntz as raw_updated_at

-- In config
merge_exclude_columns=["raw_ingested_at"],  -- Preserve first ingestion time
-- raw_updated_at will be updated on each merge (not excluded)
```

## Implementation Checklist

### Phase 1: Goldsky Sources (Plasma, Abstract)

- [ ] `raw_plasma_blocks.sql` - Add snowpipe + raw_ingested_at
- [ ] `raw_plasma_transactions.sql` - Add snowpipe + raw_ingested_at
- [ ] `raw_plasma_traces.sql` - Add snowpipe + raw_ingested_at
- [ ] `raw_plasma_events.sql` - Add snowpipe + raw_ingested_at
- [ ] `raw_abstract_blocks.sql` - Add snowpipe + raw_ingested_at (if available)
- [ ] `raw_abstract_transactions.sql` - Add snowpipe + raw_ingested_at
- [ ] `raw_abstract_traces.sql` - Add snowpipe + raw_ingested_at
- [ ] `raw_abstract_events.sql` - Add snowpipe + raw_ingested_at

**Note:** Abstract may not have Snowpipe metadata fields. Verify before implementation.

### Phase 2: Dune Sources (Kaia)

- [ ] `raw_kaia_blocks.sql` - Add raw_ingested_at
- [ ] `raw_kaia_transactions.sql` - Add raw_ingested_at
- [ ] `raw_kaia_traces.sql` - Add raw_ingested_at
- [ ] `raw_kaia_events.sql` - Add raw_ingested_at

### Phase 3: Flipside Sources (Ethereum)

- [ ] `raw_ethereum_blocks.sql` - Add raw_ingested_at
- [ ] `raw_ethereum_transactions.sql` - Add raw_ingested_at
- [ ] `raw_ethereum_traces.sql` - Add raw_ingested_at
- [ ] `raw_ethereum_events.sql` - Add raw_ingested_at
- [ ] `raw_ethereum_genesis_transactions.sql` - Add raw_ingested_at

### Phase 4: Config Updates (All Sources)

- [ ] Add `merge_exclude_columns=["raw_ingested_at"]` to all RAW model configs
- [ ] Verify incremental behavior preserves original ingestion timestamps

## Example Implementation

### Goldsky RAW Model (with Snowpipe)

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    merge_exclude_columns=["block_number", "raw_ingested_at"],  -- Preserve ingestion time
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    snowflake_warehouse='NEXTGEN_PLASMA_SMALL',
    database="RAW",
    schema="PLASMA"
) }}

with source_data as (
    select
        -- Blockchain data
        parquet_raw:block_number::number(38,0) as block_number,
        parquet_raw:block_hash::varchar(16777216) as block_hash,
        parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
        -- ... other fields ...

        -- Snowpipe metadata
        filename as filename_snowpipe,
        _load_timestamp_utc as load_timestamp_utc_snowpipe,

        -- System ingestion timestamp
        current_timestamp::timestamp_ntz as raw_ingested_at
    from {{ source("PROD_LANDING", "raw_plasma_blocks_parquet") }}
)
select *
from source_data
where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
qualify row_number() over (partition by block_number order by block_timestamp desc) = 1
```

### Non-Snowpipe RAW Model (Dune/Flipside)

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_number"],
    incremental_strategy="merge",
    merge_exclude_columns=["block_number", "raw_ingested_at"],  -- Preserve ingestion time
    -- ... other config ...
) }}

select
    block_number::number(38,0) as block_number,
    block_hash::varchar(16777216) as block_hash,
    block_timestamp::timestamp_ntz as block_timestamp,
    -- ... other fields ...

    -- System ingestion timestamp
    current_timestamp::timestamp_ntz as raw_ingested_at
from {{ source("ETHEREUM_FLIPSIDE", "fact_blocks") }}
where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
```

## Benefits

1. **Debugging**: Know exactly when data arrived at RAW layer
2. **Auditing**: Track data lineage from source file to RAW table
3. **Late-arriving data**: Identify records that arrived after their block_timestamp
4. **Incremental optimization**: Potentially filter on `load_timestamp_utc_snowpipe` for more reliable incremental loading
5. **Consistency**: All RAW models have the same metadata pattern

## Considerations

1. **Storage**: Additional columns add minimal storage overhead
2. **Performance**: `current_timestamp` is cheap; Snowpipe fields are already in landing table
3. **Schema drift**: Adding columns requires coordinated deployment
4. **Backwards compatibility**: New columns won't break downstream models (they don't reference them)

## Related Patterns

See existing `ingested_at` and `updated_at` patterns in Bronze models:
- `bronze_plasma_blocks.sql:106-107`
- `bronze_abstract_transactions.sql:152-153`

## Testing

After implementation:
1. Run full-refresh on one chain to populate `raw_ingested_at`
2. Run incremental to verify `raw_ingested_at` is preserved (not updated)
3. Query to verify Snowpipe metadata is captured correctly:

```sql
SELECT
    block_number,
    block_timestamp,
    filename_snowpipe,
    load_timestamp_utc_snowpipe,
    raw_ingested_at
FROM RAW.PLASMA.fact_blocks
ORDER BY block_number DESC
LIMIT 10;
```
