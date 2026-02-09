{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    database="SILVER",
    schema="ABSTRACT"
) }}

-- Silver layer: ACTIVE for Abstract events (exception to optimization pattern)
-- Goldsky does NOT provide tx_from/tx_to in logs (unlike Dune), so we join to transactions
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md


with bronze_events as (
    -- Reference: goldsky/bronze/bronze_abstract_events.sql
    select * from {{ ref("bronze_abstract_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

bronze_transactions as (
    -- Reference: goldsky/bronze/bronze_abstract_transactions.sql
    -- Filter transactions to same date range as events for efficient join
    select * from {{ ref("bronze_abstract_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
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
        e.origin_function_signature,  -- From Bronze (null for Goldsky)
        e.tx_succeeded,  -- From Bronze (null for Goldsky)
        e.topic_data,  -- Computed column from Bronze
        lower(t.from_address) as tx_from_address,  -- Transaction sender address (enriched from transactions)
        lower(t.to_address) as tx_to_address,  -- Transaction recipient address (enriched from transactions)
        -- Override pattern: Passed through from Bronze
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        e.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        e.chain,  -- Chain name for filtering
        e.vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        e.source_system,
        e.ingested_at,
        md5(concat_ws('|',
            e.source_row_hash,  -- Existing Bronze hash
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), '')  -- New Silver enrichment
        )) as source_row_hash,  -- Recomputed Silver hash including tx_to_address and tx_from_address
        current_timestamp::timestamp_ntz as updated_at
    from bronze_events e
    inner join bronze_transactions t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)

select * from events_enriched
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh

