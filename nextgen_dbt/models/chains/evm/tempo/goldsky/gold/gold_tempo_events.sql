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
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TEMPO_SMALL', 'NEXTGEN_TEMPO_XL')],
    database="GOLD",
    schema="TEMPO"
) }}

-- Gold layer: Production-grade EVM events (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions
-- Goldsky does NOT provide tx addresses in logs (unlike Dune), so Silver join is required
--
-- Override Pattern (from Silver):
--   has_override: Boolean indicating if decoded/enriched data is available
--   override_event_type: Type identifier for the override (e.g., 'tip20_transfer')
--   override_decoded_log: JSON containing the decoded/enriched data


with silver_events as (
    -- Reference: goldsky/silver/silver_tempo_events.sql
    -- Silver joins to transactions to get tx_from_address and tx_to_address
    select * from {{ ref("silver_tempo_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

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
    origin_function_signature,  -- Always NULL (Goldsky doesn't provide) - SCHEMA ALIGNMENT ONLY
    tx_succeeded,  -- Always NULL (Goldsky doesn't provide) - SCHEMA ALIGNMENT ONLY
    topic_data,
    tx_from_address,  -- Transaction sender address (enriched in Silver via join)
    tx_to_address,  -- Transaction recipient address (enriched in Silver via join)
    -- Override pattern: Decoded/enriched data from Silver layer
    has_override,  -- Boolean: true if decoded data available (e.g., TIP-20 transfer)
    override_event_type,  -- Type identifier for the override (e.g., 'tip20_transfer')
    override_decoded_log,  -- JSON containing the decoded/enriched data when has_override=true
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from silver_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
