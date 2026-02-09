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
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    database="GOLD",
    schema="KAIA"
) }}

-- Gold layer: Production-grade EVM events (incremental, direct from Bronze)
-- Silver layer deprecated - incremental logic moved here for efficiency
-- Dune provides tx addresses in RAW logs (already in Bronze) - no enrichment needed


select
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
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
    origin_function_signature,  -- ⚠️ Always NULL (Dune doesn't provide) - SCHEMA ALIGNMENT ONLY
    tx_succeeded,  -- ⚠️ Always NULL (Dune doesn't provide, not used in Core for events) - SCHEMA ALIGNMENT ONLY
    topic_data,  -- Computed column from Bronze
    tx_from_address,  -- From Bronze (Dune provides in RAW logs)
    tx_to_address,  -- From Bronze (Dune provides in RAW logs)
    -- Override pattern: Passed through from Bronze
    has_override,
    override_event_type,
    override_decoded_log,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    has_override,
    override_event_type,
    override_decoded_log,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash  -- Carry forward Bronze hash (no enrichment)
-- Reference: dune/bronze/bronze_kaia_events.sql
from {{ ref("bronze_kaia_events") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
and {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
