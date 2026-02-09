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
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_SMALL', 'NEXTGEN_WORLDCHAIN_XL')],
    database="GOLD",
    schema="WORLDCHAIN"
) }}

-- Gold layer: Production-grade events (incremental, from Silver)
-- Silver layer enriches events with tx_from_address/tx_to_address (Goldsky-specific)


with silver_events as (
    -- Reference: goldsky/silver/silver_worldchain_events.sql
    select * from {{ ref("silver_worldchain_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Silver for clustering and optimized joins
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
    tx_from_address,  -- Enriched in Silver from transactions join
    tx_to_address,  -- Enriched in Silver from transactions join
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    has_override,
    override_event_type,
    override_decoded_log,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from silver_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
