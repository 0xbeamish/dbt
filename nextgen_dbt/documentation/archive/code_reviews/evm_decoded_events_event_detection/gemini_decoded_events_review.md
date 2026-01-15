# Architecture Review: EVM Data Operations Standardization
**Date:** January 12, 2026
**Subject:** dbt Incremental Strategy & Performance Optimization for Cross-Chain Events

## Executive Summary
The proposed architecture correctly identifies that **UDF execution (decoding)** is the primary bottleneck. The implementation of a multi-stage "Change Data Capture" (CDC) pattern using hash-diffing is sophisticated and appropriate for this scale.

However, a critical logic flaw exists in the "New Event Detection" mechanism which poses a significant stability risk ("The Time-Bomb"). Additionally, specific dbt configurations are missing to ensure `MERGE` operations remain performant at the petabyte scale.

---

## 1. Critical Risk: The "Event Signature" Time-Bomb

### The Issue
The current logic infers whether an event signature is "new" by checking if it exists in the `downstream_hashes` CTE, which is filtered by `lookback_days` (e.g., 3 days).

**Failure Scenario:**
1.  **Day 1-3:** `Event_A` occurs and is processed.
2.  **Day 4-10:** `Event_A` stops occurring (drops out of the 3-day lookback window).
3.  **Day 11:** `Event_A` occurs again.
4.  **Result:** The logic checks the last 3 days, does not see `Event_A`, incorrectly flags it as a **NEW** event signature, and triggers a **Full Historical Load** for that event type on that chain.

### The Solution: Persistent State Table
You cannot infer "Global Existence" from a "Local Window." You must create a lightweight incremental model that acts as a registry of all seen event signatures.

**Action Item:** Create `int_evm_event_signatures` (code provided in Section 4).

---

## 2. Optimization: Handling UDF Logic Updates

### The Issue
The current `pre_enrichment_hash` (Stage 3) is calculated using:
`md5(upstream_hash | event_name | event_info)`

If you update the **logic** of the UDF (e.g., `decode_evm_event_log_v5`) to fix a bug, but the input data (upstream/dimensions) hasn't changed, the pre-enrichment hash remains the same. The row will be filtered out in Stage 3, and the new UDF logic will never run.

### The Solution: Semantic Versioning in Hash
Inject a version string into the hash. When you update the UDF code, you manually bump this string in the dbt model to force reprocessing.

**Code Change:**
```sql
md5(concat_ws('|',
    e.source_row_hash,
    coalesce(ed.event_name, ''),
    coalesce(ed.event_info::varchar, ''),
    'v1.0' -- <--- UPDATE THIS STRING when UDF logic changes to force re-decode
)) as pre_enrichment_hash
```

---

## 3. Performance: Merge Optimization

### The Issue
With `incremental_strategy="merge"` on billions of rows, Snowflake must scan the target table to align keys. Without help, it may scan too many micro-partitions.

### The Solution: Incremental Predicates
Add `incremental_predicates` to the config block. This forces Snowflake to limit the target table scan to the relevant time/chain partition during the MERGE operation.

**Config Change:**
```sql
{{ config(
    ...
    incremental_predicates = [
      "dbt_internal_dest.block_date >= dateadd(day, -" ~ var('lookback_days', 7) ~ ", sysdate())",
      "dbt_internal_dest.artemis_chain_id in (select distinct artemis_chain_id from " ~ this ~ ")"
    ]
) }}
```

---

## 4. Implementation Guide

### A. New Model: `int_evm_event_signatures`
*Create this new model to track distinct signatures globally without scanning the massive fact table.*

```sql
{{ config(
    materialized='incremental',
    unique_key=['artemis_chain_id', 'topic_0', 'indexed_topic_count'],
    merge_exclude_columns=['first_seen_at'],
    cluster_by=['artemis_chain_id']
) }}

select distinct
    artemis_chain_id,
    topic_0,
    array_size(topics) - 1 as indexed_topic_count,
    min(ingested_at) as first_seen_at,
    max(ingested_at) as last_seen_at
from {{ ref('fact_evm_events') }}
where 
    {% if is_incremental() %}
        ingested_at >= (select max(last_seen_at) from {{ this }})
    {% else %}
        1=1
    {% endif %}
group by 1, 2, 3
```

### B. Updated Logic: `core.evm.decoded_events`
*Apply the changes to your main model.*

```sql
-- [Previous CTEs...]

existing_event_signatures as (
    -- FIX: Source from the state table, NOT the downstream window
    select topic_0, indexed_topic_count, artemis_chain_id
    from {{ ref('int_evm_event_signatures') }}
),

events as (
    -- [Select columns...]
    from {{ ref("fact_evm_events") }} e
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            (
                -- Case 1: NEW CHAIN (Full Load)
                e.artemis_chain_id not in (select artemis_chain_id from existing_chains)
            )
            or (
                -- Case 2: NEW EVENT SIGNATURE (Full Load for this event)
                -- Now safe because existing_event_signatures has GLOBAL history
                e.artemis_chain_id in (select artemis_chain_id from existing_chains)
                and (e.topic_0, array_size(e.topics)-1, e.artemis_chain_id) not in (
                    select topic_0, indexed_topic_count, artemis_chain_id
                    from existing_event_signatures
                )
            )
            or (
                -- Case 3: EXISTING CHAIN + EXISTING EVENT (Incremental Window)
                e.artemis_chain_id in (select artemis_chain_id from existing_chains)
                and (e.topic_0, array_size(e.topics)-1, e.artemis_chain_id) in (
                    select topic_0, indexed_topic_count, artemis_chain_id
                    from existing_event_signatures
                )
                and e.block_date >= dateadd(day, -{{ lookback_days }}, sysdate())
            )
        {% endif %}
),

events_with_dim_hash as (
    -- [Joins...]
    -- FIX: Add version string to hash
    md5(concat_ws('|',
        e.source_row_hash,
        coalesce(ed.event_name, ''),
        coalesce(ed.event_info::varchar, ''),
        'v1.0' -- Bump to 'v1.1' to force re-decode if UDF logic changes
    )) as pre_enrichment_hash
    -- [Rest of query...]
)
```