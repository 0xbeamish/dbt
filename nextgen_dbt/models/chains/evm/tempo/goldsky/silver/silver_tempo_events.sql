{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TEMPO_SMALL', 'NEXTGEN_TEMPO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="TEMPO",
    group="tempo"
) }}

-- Silver layer: ACTIVE for Tempo events (exception to optimization pattern)
-- Goldsky does NOT provide tx_from/tx_to in logs (unlike Dune), so we join to transactions
-- Also joins to TIP-20 transfers for decoded token transfer data (Tempo's enshrined stablecoin standard)
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
--
-- TIP-20 decoded event data arrives pre-packed as additional_chain_metadata from Bronze tip20 model
-- Silver attaches via COALESCE (tip20 takes precedence over base event metadata)


with bronze_events as (
    -- Reference: goldsky/bronze/bronze_tempo_events.sql
    select * from {{ ref("bronze_tempo_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

bronze_transactions as (
    -- Reference: goldsky/bronze/bronze_tempo_transactions.sql
    -- Filter transactions to same date range as events for efficient join
    select * from {{ ref("bronze_tempo_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

bronze_tip20_transfers as (
    -- Reference: goldsky/bronze/bronze_tempo_tip20_transfers.sql
    -- TIP-20 is Tempo's enshrined stablecoin token standard
    -- Filter to same date range as events for efficient join
    select * from {{ ref("bronze_tempo_tip20_transfers") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

events_enriched as (
    -- Join to transactions to get tx_to_address and tx_from_address
    -- Left join to TIP-20 transfers for decoded token transfer data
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
        -- TIP-20: Pre-decoded transfer data from bronze_tip20_transfers (built at Bronze, not repacked here)
        -- COALESCE: tip20 metadata takes precedence; falls back to base event metadata (NULL for Tempo)
        coalesce(tip20.additional_chain_metadata, e.additional_chain_metadata) as additional_chain_metadata,
        e.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        e.chain,  -- Chain name for filtering
        e.vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
        e.source_system,
        e.ingested_at,
        -- Recomputed Silver hash including tx addresses and TIP-20 decoded data
        md5(concat_ws('|',
            e.source_row_hash,  -- Existing Bronze hash
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), ''),
            coalesce(t.origin_function_signature, ''),
            coalesce(t.tx_succeeded::varchar, ''),
            coalesce(tip20.source_row_hash, '')  -- Hash chain from bronze tip20 (avoids JSON serialization)
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as updated_at
    from bronze_events e
    left join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
    -- TIP-20 join is 1:1: bronze_tip20_transfers has unique_key=[transaction_hash, event_index]
    left join bronze_tip20_transfers tip20
        on e.transaction_hash = tip20.transaction_hash
        and e.event_index = tip20.event_index
)

select * from events_enriched
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
