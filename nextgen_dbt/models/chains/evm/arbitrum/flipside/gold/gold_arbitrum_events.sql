{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_MEDIUM', 'NEXTGEN_ARBITRUM_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="ARBITRUM",
    group="arbitrum"
) }}

-- Gold layer: Production-grade EVM events (incremental, direct from Bronze)
-- Silver layer deprecated - incremental logic moved here for efficiency
-- Flipside provides tx addresses in RAW (already in Bronze) - no enrichment needed
-- Column schema: gold_columns('evm', 'events') — see macros/config/gold_schema.sql
-- Notes: origin_function_signature and tx_succeeded populated (Flipside provides)
-- Notes: additional_chain_metadata NULL for Arbitrum (no chain-specific event data)
-- Reference: flipside/bronze/bronze_arbitrum_events.sql

select
    {{ gold_columns('evm', 'events') }}
from {{ ref("bronze_arbitrum_events") }}
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
