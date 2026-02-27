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
    database="GOLD",
    schema="TEMPO",
    group="tempo"
) }}

-- Gold layer: Production-grade EVM events (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions
-- Goldsky does NOT provide tx addresses in logs (unlike Dune), so Silver join is required
-- Column schema: gold_columns('evm', 'events') — see macros/config/gold_schema.sql
-- Notes: origin_function_signature and tx_succeeded always NULL (Goldsky doesn't provide) - schema alignment only
-- Notes: tx_from_address and tx_to_address enriched in Silver via transactions join
-- Notes: additional_chain_metadata contains decoded_event_data for TIP-20 transfers (NULL for non-TIP-20 events)
--
-- additional_chain_metadata domains:
--   decoded_event_data: TIP-20 decoded transfer data (Tempo's enshrined stablecoin standard)
--     - event_type: 'tip20_transfer'
--     - decoded_log: full decoded transfer payload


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
    {{ gold_columns('evm', 'events') }}
from silver_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
