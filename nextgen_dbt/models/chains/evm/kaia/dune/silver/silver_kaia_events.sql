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
    schema="KAIA"
) }}

-- Silver layer: VM-agnostic event schema
-- Reads from Bronze, preserves bronze hash, recomputes Silver hash
-- DUNE SIMPLIFICATION: tx_to_address and tx_from_address already in Bronze (from Dune logs)!
-- No join needed - just carry forward from Bronze

with bronze_events as (
    -- Reference: dune/bronze/bronze_kaia_events.sql
    select * from {{ ref("bronze_kaia_events") }}
    where {{ date_based_incremental_filter(
        date_column='block_date',
        lookback_days=3
    ) }}
)

select
    -- Maintain exact column order to match Ethereum Silver events schema
    e.block_number,
    e.block_timestamp,
    e.block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    e.transaction_hash,
    e.transaction_index,  -- Standardized naming (from Bronze)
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
    e.source_row_hash as bronze_source_row_hash,  -- Preserve original Bronze hash for lineage
    -- ✅ DUNE SIMPLIFICATION: tx_to_address and tx_from_address already in Bronze (from Dune logs)!
    e.tx_to_address,  -- Already in Bronze (from Dune's TX_TO_HEX)
    e.tx_from_address,  -- Already in Bronze (from Dune's TX_FROM_HEX)
    -- Recompute Silver hash including tx_to_address and tx_from_address
    -- Note: Bronze hash already includes these, but we recompute for consistency with Ethereum pattern
    -- Use the Bronze hash directly since it already includes tx addresses
    md5(concat_ws('|',
        e.source_row_hash,  -- Existing Bronze hash (already includes tx addresses from Dune)
        coalesce(e.tx_to_address, ''),  -- Explicitly include for Silver hash consistency
        coalesce(e.tx_from_address, '')  -- Explicitly include for Silver hash consistency
    )) as source_row_hash,  -- Recomputed Silver hash
    current_timestamp::timestamp_ntz as updated_at
from bronze_events e
where {{ hash_based_incremental_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash') }}

