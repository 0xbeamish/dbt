{{ config(
    materialized='incremental',
    incremental_strategy='append',
    unique_key=["snapshot_ts", "fqn", "artemis_chain_id"],
    database="CORE",
    schema="OBSERVABILITY",
    alias="evm_fact_table_observations",
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["observability", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_observability", false),
    group="observability"
) }}

/*
EVM FACT TABLE OBSERVATIONS - Append-only snapshots of chain coverage across EVM fact tables

Purpose:
    Track metadata about which chains exist in which fact tables.
    Pure append design captures every observation for full audit trail.

Design:
    - Every dbt run appends new rows (no updates/deletes)
    - snapshot_ts captures exact observation time
    - is_latest computed dynamically via window function
    - Full history preserved for trending and debugging

IMPORTANT: This table is NOT used for incremental loading logic.
    - Fact tables query themselves to detect new chains
    - This is purely for reporting and observability

Columns:
    - snapshot_ts: Timestamp of this observation
    - snapshot_date: Date of this observation (for easier filtering)
    - vm_type: Virtual machine type (always 'evm' for this table)
    - fact_type: Type of fact table (blocks, events, transactions, traces)
    - fqn: Fully qualified table name (e.g., GOLD.EVM.fact_blocks)
    - artemis_chain_id: Unique chain identifier
    - chain: Human-readable chain name from dimension table
    - first_block_timestamp: Earliest block timestamp for this chain in fact table
    - last_block_timestamp: Latest block timestamp for this chain in fact table
    - last_processed_at: When this chain was last ingested
    - record_count: Total records for this chain/fact_type
    - is_latest: True for most recent observation per fact_type/chain (computed dynamically)

Example Queries:
    -- Current state (latest observation per chain/fact_type)
    SELECT * FROM {{ this }} WHERE is_latest = true;
    
    -- Trend record_count over time
    SELECT snapshot_ts, chain, fact_type, record_count
    FROM {{ this }}
    WHERE artemis_chain_id = 'ethereum'
    ORDER BY snapshot_ts;
    
    -- Daily growth rate (using daily aggregates)
    WITH daily AS (
        SELECT snapshot_date, chain, fact_type, max(record_count) as record_count
        FROM {{ this }}
        GROUP BY 1, 2, 3
    )
    SELECT *, record_count - lag(record_count) over (partition by chain, fact_type order by snapshot_date) as daily_growth
    FROM daily;
    
    -- When did a chain first appear?
    SELECT fact_type, chain, min(snapshot_ts) as first_seen
    FROM {{ this }}
    GROUP BY 1, 2;
    
    -- How many observations per day?
    SELECT snapshot_date, count(*) as observation_count
    FROM {{ this }}
    GROUP BY 1
    ORDER BY 1 DESC;
*/

with all_fact_data as (
    select
        'evm' as vm_type,
        'blocks' as fact_type,
        'GOLD.EVM.fact_blocks' as fqn,
        artemis_chain_id,
        block_timestamp,
        ingested_at
    from {{ ref('fact_evm_blocks') }}

    union all

    select
        'evm' as vm_type,
        'events' as fact_type,
        'GOLD.EVM.fact_events' as fqn,
        artemis_chain_id,
        block_timestamp,
        ingested_at
    from {{ ref('fact_evm_events') }}

    union all

    select
        'evm' as vm_type,
        'transactions' as fact_type,
        'GOLD.EVM.fact_transactions' as fqn,
        artemis_chain_id,
        block_timestamp,
        ingested_at
    from {{ ref('fact_evm_transactions') }}

    union all

    select
        'evm' as vm_type,
        'traces' as fact_type,
        'GOLD.EVM.fact_traces' as fqn,
        artemis_chain_id,
        block_timestamp,
        ingested_at
    from {{ ref('fact_evm_traces') }}
),

-- Aggregate to get metadata per fact_type + chain
aggregated as (
    select
        current_timestamp()::timestamp_ntz as snapshot_ts,
        current_date::date as snapshot_date,
        vm_type,
        fact_type,
        fqn,
        artemis_chain_id,
        min(block_timestamp) as first_block_timestamp,
        max(block_timestamp) as last_block_timestamp,
        max(ingested_at) as last_processed_at,
        count(*) as record_count
    from all_fact_data
    group by 3, 4, 5, 6  -- vm_type, fact_type, fqn, artemis_chain_id
),

-- Enrich with chain name from dimension table
enriched as (
    select
        a.snapshot_ts,
        a.snapshot_date,
        a.vm_type,
        a.fact_type,
        a.fqn,
        a.artemis_chain_id,
        coalesce(c.chain, 'unknown') as chain,
        coalesce(c.display_name, c.chain, 'Unknown') as chain_display_name,
        a.first_block_timestamp,
        a.last_block_timestamp,
        a.last_processed_at,
        a.record_count
    from aggregated a
    left join {{ ref('gold_chains_metadata') }} c
        on a.artemis_chain_id = c.artemis_chain_id
        and c.is_current = true
),

-- Compute is_latest dynamically using window function
-- Note: This only works correctly within a single batch; for cross-batch accuracy,
-- query with: WHERE snapshot_ts = (SELECT MAX(snapshot_ts) FROM table WHERE fact_type = X AND chain = Y)
with_is_latest as (
    select
        *,
        snapshot_ts = max(snapshot_ts) over (partition by fact_type, artemis_chain_id) as is_latest
    from enriched
)

select * from with_is_latest
