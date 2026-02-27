{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="OPTIMISM",
    group="optimism"
) }}

-- Gold layer: Production-grade EVM events (incremental, from Silver)
-- Silver layer ACTIVE for Optimism - unions genesis token transfers with regular events
-- Genesis token transfers represent pre-existing stablecoin balances at mainnet launch (2021-11-11)
-- Column schema: gold_columns('evm', 'events') — see macros/config/gold_schema.sql
-- Notes: origin_function_signature and tx_succeeded populated (Flipside provides)
-- Notes: additional_chain_metadata contains decoded_event_data for genesis transfers; NULL for regular events
-- Reference: flipside/silver/silver_optimism_events.sql (unions bronze events + genesis token transfers)


select
    {{ gold_columns('evm', 'events') }}
from {{ ref("silver_optimism_events") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
and {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
