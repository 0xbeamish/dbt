{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["realtime"],
    database="SILVER",
    schema="ETHEREUM"
) }}

-- Silver layer: VM-agnostic event schema
-- Reads from Bronze, adds chain/vm_type, injects tx_to_address and tx_from_address, recomputes row_hash

with bronze_events as (
    -- Reference: flipside/bronze/bronze_ethereum_events.sql
    select * from {{ ref("bronze_ethereum_events") }}
    where {{ date_based_incremental_filter(
        date_column='block_date',
        lookback_days=3
    ) }}
),

events_enriched as (
    -- Join to transactions to get tx_to_address and tx_from_address, then recompute hash
    -- Preserve Bronze hash for data lineage and debugging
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
        e.origin_from_address,
        e.origin_to_address,
        e.origin_function_signature,
        e.tx_succeeded,
        e.topic_data,  -- Computed column from Bronze
        e.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        e.vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
        e.source_system,
        e.ingested_at,
        e.source_row_hash as bronze_source_row_hash,  -- Preserve original Bronze hash
        lower(t.to_address) as tx_to_address,  -- Transaction recipient address
        lower(t.from_address) as tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
        md5(concat_ws('|',
            e.source_row_hash,  -- Existing Bronze hash
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), '')  -- New Silver enrichment
        )) as source_row_hash,  -- Recomputed Silver hash including tx_to_address and tx_from_address
        current_timestamp::timestamp_ntz as updated_at
    from bronze_events e
    inner join {{ ref("silver_ethereum_transactions") }} t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)

select * from events_enriched
where {{ hash_based_incremental_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash') }}

