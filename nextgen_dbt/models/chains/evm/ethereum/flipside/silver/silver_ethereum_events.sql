{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="ETHEREUM"
) }}

-- Silver layer: VM-agnostic event schema
-- Reads from Bronze (Flipside provides tx addresses in RAW, already in Bronze)
-- Simple pass-through from Bronze - no enrichment needed

{% set lookback_days = var('lookback_days', 3) %}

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
    origin_function_signature,
    tx_succeeded,
    topic_data,  -- Computed column from Bronze
    tx_from_address,  -- From Bronze (Flipside provides in RAW)
    tx_to_address,  -- From Bronze (Flipside provides in RAW)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    source_system,
    ingested_at,
    source_row_hash,  -- Carry forward Bronze hash (no enrichment in Silver)
    updated_at
-- Reference: flipside/bronze/bronze_ethereum_events.sql
from {{ ref("bronze_ethereum_events") }}
where {{ date_based_incremental_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
and {{ hash_based_incremental_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash') }}

