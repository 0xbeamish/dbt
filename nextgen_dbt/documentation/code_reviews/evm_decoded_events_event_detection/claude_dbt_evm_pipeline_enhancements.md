# dbt EVM Pipeline Performance Enhancements

## Overview

This document outlines recommended enhancements for the unified EVM blockchain data pipeline, focusing on performance at scale (billions of records) and maintainability.

---

## Issue 1: NOT IN Subqueries (High Priority)

### Problem

Multiple `NOT IN` patterns with composite tuples perform poorly at scale:

```sql
-- Current implementation (problematic)
(e.topic_0, array_size(e.topics) - 1, e.artemis_chain_id) not in (
    select topic_0, indexed_topic_count, artemis_chain_id
    from existing_event_signatures
)
```

Snowflake's optimizer often struggles with `NOT IN` on multi-column tuples, potentially causing repeated materialization and scanning.

### Solution A: LEFT JOIN + NULL Check (Recommended)

```sql
-- In the events CTE, replace NOT IN with explicit JOIN
left join existing_event_signatures ees
    on e.topic_0 = ees.topic_0
    and array_size(e.topics) - 1 = ees.indexed_topic_count
    and e.artemis_chain_id = ees.artemis_chain_id
where ees.topic_0 is null  -- NULL means "new event signature"
```

### Solution B: NOT EXISTS (Alternative)

```sql
where not exists (
    select 1 from existing_event_signatures ees
    where e.topic_0 = ees.topic_0
      and array_size(e.topics) - 1 = ees.indexed_topic_count
      and e.artemis_chain_id = ees.artemis_chain_id
)
```

### Refactored events CTE

```sql
events as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,
        e.tx_from_address,
        e.artemis_chain_id,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash,
        array_size(e.topics) - 1 as indexed_topic_count,
        -- Flag for filtering logic
        case 
            when ec.artemis_chain_id is null then 'new_chain'
            when ees.topic_0 is null then 'new_event_signature'
            else 'existing'
        end as load_type
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec
        on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees
        on e.topic_0 = ees.topic_0
        and array_size(e.topics) - 1 = ees.indexed_topic_count
        and e.artemis_chain_id = ees.artemis_chain_id
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            -- New chain or new event signature: full load
            ec.artemis_chain_id is null
            or ees.topic_0 is null
            -- Existing chain + event: incremental window only
            or e.block_date >= dateadd(day, -{{ lookback_days }}, current_date())
        {% endif %}
)
```

---

## Issue 2: Config-Driven UNION ALL (Medium Priority)

### Problem

Adding a new chain requires editing SQL, which contradicts the goal of future-proofing.

### Solution

Use a Jinja loop driven by project configuration.

#### Step 1: Update dbt_project.yml

```yaml
vars:
  evm_chains:
    - name: ethereum
      ref: gold_ethereum_events
    - name: kaia
      ref: gold_kaia_events
    - name: abstract
      ref: gold_abstract_events
    # To add a new chain, just add an entry here:
    # - name: base
    #   ref: gold_base_events
```

#### Step 2: Refactor fact_evm_events.sql

```sql
{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "event_index", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="EVM"
) }}

{% set lookback_days = var('lookback_days', 3) %}
{% set evm_chains = var('evm_chains', []) %}

with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id
        from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

unified_events as (
    {% for chain in evm_chains %}
    {% if not loop.first %}UNION ALL{% endif %}
    -- Chain: {{ chain.name }}
    select * from {{ ref(chain.ref) }} ge_{{ chain.name }}
    where {{ chain_aware_incremental_filter(
        'ge_' ~ chain.name,
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    {% endfor %}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    artemis_chain_id,
    vm_type,
    tx_to_address,
    tx_from_address,
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
from unified_events
```

---

## Issue 3: INNER JOIN Drops Unknown Events (Medium Priority)

### Problem

```sql
inner join PC_DBT_DB.PROD.dim_events_silver ed
    on e.topic_0 = ed.topic_zero
    and e.indexed_topic_count = ed.indexed_topic_count
```

Events with signatures not in `dim_events_silver` are silently dropped. This may be intentional, but it's a data quality risk if not documented.

### Solution A: Document Intentional Filtering

Add explicit documentation if this is desired behavior:

```sql
-- INTENTIONAL: Only process events with known signatures in dim_events_silver
-- Unknown events are excluded from decoded_events by design
-- To add new event types, first add them to dim_events_silver
inner join {{ ref("dim_events_silver") }} ed
    on e.topic_0 = ed.topic_zero
    and e.indexed_topic_count = ed.indexed_topic_count
```

### Solution B: LEFT JOIN for Auditability

If you want visibility into unmatched events:

```sql
events_with_dim_hash as (
    select
        e.*,
        ed.event_name,
        ed.event_info,
        case when ed.topic_zero is null then true else false end as is_unknown_event,
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(ed.event_name, '__UNKNOWN__'),
            coalesce(ed.event_info::varchar, '')
        )) as pre_enrichment_hash
    from events e
    left join {{ ref("dim_events_silver") }} ed
        on e.topic_0 = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count
),

-- Then filter downstream if needed
pre_filtered_events as (
    select * from events_with_dim_hash
    where not is_unknown_event  -- Explicit filter, auditable
    -- OR keep unknown events and handle them differently
)
```

---

## Issue 4: Repeated array_size() Calls (Low Priority)

### Problem

`array_size(e.topics) - 1` is computed multiple times across CTEs.

### Solution

Compute once in `events` CTE, reference alias everywhere:

```sql
events as (
    select
        -- ... other columns ...
        array_size(e.topics) - 1 as indexed_topic_count  -- Compute ONCE
    from {{ ref("fact_evm_events") }} e
    -- ...
),

events_with_dim_hash as (
    select e.*, ed.event_name, ed.event_info
    from events e
    inner join {{ ref("dim_events_silver") }} ed
        on e.topic_0 = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count  -- Use alias
),

-- All downstream CTEs use e.indexed_topic_count, never recompute
```

---

## Issue 5: MERGE Performance at Scale (Medium Priority)

### Problem

MERGE can be expensive when target table has billions of rows, even with clustering.

### Solution Options

#### Option A: Profile First

Before changing, measure actual MERGE performance:

```sql
-- Run this after an incremental build
select *
from table(information_schema.query_history())
where query_text ilike '%decoded_events%'
order by start_time desc
limit 10;
```

#### Option B: DELETE + INSERT Pattern

If MERGE is slow, consider replacing with:

```sql
{{ config(
    materialized="incremental",
    incremental_strategy="delete+insert",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    -- ...
) }}
```

#### Option C: Partition-Based INSERT OVERWRITE

If you're only touching recent dates:

```sql
-- Pseudo-code concept
delete from {{ this }}
where block_date >= dateadd(day, -{{ lookback_days }}, current_date())
  and artemis_chain_id in (select distinct artemis_chain_id from new_data);

insert into {{ this }}
select * from new_data;
```

---

## Issue 6: Flexible Lookback Configuration (Low Priority)

### Problem

The 3-day lookback assumption may not handle:
- Late-arriving blockchain data
- UDF fixes requiring historical reprocessing

### Solution

Add force_full_refresh parameter:

```sql
{% set lookback_days = var('lookback_days', 3) %}
{% set force_full_refresh = var('force_full_refresh', false) %}
{% set custom_start_date = var('custom_start_date', none) %}

-- In WHERE clauses:
{% if force_full_refresh or not is_incremental() %}
    1=1  -- Full scan
{% elif custom_start_date is not none %}
    e.block_date >= '{{ custom_start_date }}'::date  -- Custom range
{% else %}
    e.block_date >= dateadd(day, -{{ lookback_days }}, current_date())
{% endif %}
```

Usage:

```bash
# Normal incremental
dbt run -s decoded_events

# Force full refresh without dropping table
dbt run -s decoded_events --vars '{"force_full_refresh": true}'

# Reprocess from specific date
dbt run -s decoded_events --vars '{"custom_start_date": "2024-01-01"}'
```

---

## Issue 7: Multi-Stage Hash Filtering Complexity

### Concern

The 5-stage hash filtering adds complexity. Is the pre-enrichment hash (Stage 3) actually saving meaningful UDF calls?

### Recommendation: Measure Before Optimizing

Add logging to quantify actual savings:

```sql
-- Temporary: Add counts for analysis
{% if var('debug_hash_filtering', false) %}
with stage_counts as (
    select
        'events_loaded' as stage,
        count(*) as row_count
    from events
    union all
    select 'after_pre_enrichment_filter', count(*)
    from pre_filtered_events
    union all
    select 'after_final_filter', count(*)
    from filtered_decoded_events
)
select * from stage_counts;
{% endif %}
```

Run for a week and analyze:

```sql
-- If Stage 3 only filters <20% of rows, consider removing it
-- Formula: (events_loaded - after_pre_enrichment_filter) / events_loaded
```

### Simplified Alternative (if Stage 3 shows minimal benefit)

```sql
-- Remove pre_filtered_events CTE entirely
-- Go directly from events_with_dim_hash to decoded_events
-- Only do hash check after UDF (single stage)

decoded_events as (
    select
        e.*,
        pc_dbt_db.prod.decode_evm_event_log_v5(e.event_info, e.data, e.topics) as decoded_log_with_status,
        -- ... hash computation ...
    from events_with_dim_hash e
),

filtered_decoded_events as (
    select de.*
    from decoded_events de
    left join downstream_hashes dh
        on de.transaction_hash = dh.transaction_hash
        and de.event_index = dh.event_index
        and de.artemis_chain_id = dh.artemis_chain_id
    where dh.existing_final_hash is null
       or de.source_row_hash != dh.existing_final_hash
)
```

---

## Summary Checklist

| Issue | Priority | Complexity | Status |
|-------|----------|------------|--------|
| Refactor NOT IN to JOINs | High | Medium | ☐ |
| Config-driven UNION ALL | Medium | Low | ☐ |
| Document/fix INNER JOIN behavior | Medium | Low | ☐ |
| Compute array_size once | Low | Low | ☐ |
| Profile MERGE performance | Medium | Medium | ☐ |
| Add force_full_refresh var | Low | Low | ☐ |
| Measure hash filtering stages | Medium | Low | ☐ |

---

## Testing Recommendations

### Before Deploying Changes

1. **Row count validation**: Compare output row counts before/after refactor
2. **Hash validation**: Sample 1000 random rows, verify hashes match
3. **Performance comparison**: Run both versions on same data, compare query time

### Suggested Test Query

```sql
-- Compare old vs new implementation
with old_results as (
    select transaction_hash, event_index, artemis_chain_id, source_row_hash
    from {{ ref('decoded_events_old') }}
    where block_date >= dateadd(day, -3, current_date())
),
new_results as (
    select transaction_hash, event_index, artemis_chain_id, source_row_hash
    from {{ ref('decoded_events_new') }}
    where block_date >= dateadd(day, -3, current_date())
)
select
    'only_in_old' as diff_type,
    count(*) as row_count
from old_results o
left join new_results n using (transaction_hash, event_index, artemis_chain_id)
where n.transaction_hash is null

union all

select 'only_in_new', count(*)
from new_results n
left join old_results o using (transaction_hash, event_index, artemis_chain_id)
where o.transaction_hash is null

union all

select 'hash_mismatch', count(*)
from old_results o
join new_results n using (transaction_hash, event_index, artemis_chain_id)
where o.source_row_hash != n.source_row_hash;
```

---

## Next Steps

1. Start with Issue 1 (NOT IN refactor) - highest impact
2. Implement Issue 2 (config-driven UNION) - best maintainability win
3. Profile current MERGE performance before deciding on Issue 5
4. Add debug logging (Issue 7) to validate hash filtering value
