{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_MEDIUM', 'NEXTGEN_WORLDCHAIN_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="WORLDCHAIN",
    group="worldchain"
) }}

-- Gold layer: Production-grade events (incremental, from Silver)
-- Silver layer enriches events with tx_from_address/tx_to_address (Goldsky-specific)
-- Column schema: gold_columns('evm', 'events') — see macros/config/gold_schema.sql
-- Notes: tx_from_address and tx_to_address enriched in Silver via transactions join
-- Notes: additional_chain_metadata NULL for World Chain (no chain-specific event data)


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
    {{ gold_columns('evm', 'events') }}
from silver_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
