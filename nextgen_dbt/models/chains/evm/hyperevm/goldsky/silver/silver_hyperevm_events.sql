{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_HYPEREVM_SMALL', 'NEXTGEN_HYPEREVM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="HYPEREVM",
    group="hyperevm"
) }}

-- Silver layer: ACTIVE for HyperEVM events (exception to optimization pattern)
-- 1. Goldsky does NOT provide tx_from/tx_to in logs, so we join to transactions
-- 2. UNION ALL of main events + backfill + missing events (on full refresh only)
-- See: documentation/overview/SPECIAL_CASES.md (Case 9: HyperEVM Backfill & Missing Events)
--
-- MATERIALIZATION: Incremental merge with intentional full-refresh-only backfill inclusion
-- ========================================================================================
-- INTENDED BEHAVIOR: Backfill and missing events are ONLY included during --full-refresh.
-- This is by design because:
--   1. Backfill/missing sources contain STATIC historical gap-fill data (one-time recovery)
--   2. These sources do not receive new data - they are fixed datasets from past incidents
--   3. Including them in every incremental run would be wasteful (O(n) anti-joins on static data)
--   4. If new gaps are discovered, they should be added to the source + trigger full refresh
--
-- WHEN TO FULL REFRESH:
--   - Initial deployment
--   - After adding new records to backfill/missing sources
--   - After schema changes


with bronze_events as (
    -- Reference: goldsky/bronze/bronze_hyperevm_events.sql
    select * from {{ ref("bronze_hyperevm_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

{% if not is_incremental() %}
bronze_backfill as (
    -- Reference: goldsky/bronze/bronze_hyperevm_backfill_events.sql
    -- Backfill events - only included on full refresh
    -- Contains historical gap-fill data from Goldsky backfill source
    select * from {{ ref("bronze_hyperevm_backfill_events") }}
),

bronze_missing as (
    -- Reference: goldsky/bronze/bronze_hyperevm_missing_events.sql
    -- Missing events - only included on full refresh
    -- Contains manual gap-fill for known missing events
    select * from {{ ref("bronze_hyperevm_missing_events") }}
),

-- ANTI-JOIN LOOKUP TABLES
-- =======================
-- We pre-compute distinct transaction hashes for O(n) anti-join lookups
-- instead of O(n*m) NOT IN subquery scans on large datasets.
--
-- Two lookup tables needed because exclusion rules differ:
--   - bronze_events excludes ONLY backfill hashes
--   - missing excludes BOTH main AND backfill hashes

-- Lookup 1: Backfill hashes only (for excluding bronze_events that overlap with backfill)
backfill_tx_hashes as (
    select distinct transaction_hash from bronze_backfill
),

-- Lookup 2: Combined main + backfill hashes (for excluding missing events)
-- UNION ALL is safe here because:
--   1. Each source already has DISTINCT
--   2. For anti-join, we only need to know if hash EXISTS (duplicates don't matter)
--   3. UNION ALL avoids unnecessary sort/dedupe step
main_and_backfill_tx_hashes as (
    select distinct transaction_hash from bronze_events
    union all
    select distinct transaction_hash from bronze_backfill
),
{% endif %}

-- Unified events: UNION ALL of main + backfill + missing (deduped)
-- Priority: backfill > main > missing (backfill takes precedence)
-- Uses LEFT JOIN anti-pattern for O(n) hash lookups instead of O(n*m) NOT IN scans
unified_events as (
    {% if not is_incremental() %}
    -- Main events: exclude transactions that exist in backfill (backfill takes precedence)
    select e.* from bronze_events e
    left join backfill_tx_hashes b on e.transaction_hash = b.transaction_hash
    where b.transaction_hash is null
    union all
    -- Backfill events: include all (highest priority)
    select * from bronze_backfill
    union all
    -- Missing events: exclude transactions that exist in main or backfill (gap-fill only)
    select m.* from bronze_missing m
    left join main_and_backfill_tx_hashes mb on m.transaction_hash = mb.transaction_hash
    where mb.transaction_hash is null
    {% else %}
    -- Incremental: only process main bronze events
    select * from bronze_events
    {% endif %}
),

bronze_transactions as (
    -- Reference: goldsky/bronze/bronze_hyperevm_transactions.sql
    -- Filter transactions to same date range as events for efficient join
    select * from {{ ref("bronze_hyperevm_transactions") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    {% endif %}
    -- On full refresh, no filter - need all transactions for backfill/missing joins
),

events_enriched as (
    -- Join to transactions to get tx_to_address and tx_from_address, then recompute hash
    -- Preserve Bronze hash for data lineage and debugging
    -- Goldsky limitation: tx addresses not in logs, must join to transactions
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topics,
        e.topic_0,
        e.topic_1,
        e.topic_2,
        e.topic_3,
        e.data,
        e.event_removed,
        t.origin_function_signature,  -- Enriched from transactions (left(input, 10))
        t.tx_succeeded,  -- Enriched from transactions
        e.topic_data,  -- Computed column from Bronze
        lower(t.from_address) as tx_from_address,  -- Transaction sender address (enriched from transactions)
        lower(t.to_address) as tx_to_address,  -- Transaction recipient address (enriched from transactions)
        e.source_unique_id,  -- Passed through from Bronze (Goldsky internal ID)
        e.additional_chain_metadata,  -- Passed through from Bronze (NULL for HyperEVM)
        e.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        e.chain,  -- Chain name for filtering
        e.vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
        e.source_system,
        e.ingested_at,
        md5(concat_ws('|',
            e.source_row_hash,  -- Existing Bronze hash
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), ''),
            coalesce(t.origin_function_signature, ''),
            coalesce(t.tx_succeeded::varchar, '')
        )) as source_row_hash,  -- Recomputed Silver hash including all enriched fields
        current_timestamp::timestamp_ntz as updated_at
    from unified_events e
    left join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)

select * from events_enriched
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
