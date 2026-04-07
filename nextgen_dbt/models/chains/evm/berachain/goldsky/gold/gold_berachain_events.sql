{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_BERACHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BERACHAIN_SMALL', 'NEXTGEN_BERACHAIN_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="BERACHAIN",
    group="berachain"
) }}

-- Gold layer: Production-grade EVM events (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions
-- Goldsky does NOT provide tx addresses in logs (unlike Dune), so Silver join is required
-- Column schema: gold_columns('evm', 'events') — see macros/config/gold_schema.sql
-- Notes: origin_function_signature and tx_succeeded always NULL (Goldsky doesn't provide) - schema alignment only
-- Notes: tx_from_address and tx_to_address enriched in Silver via transactions join
-- Notes: additional_chain_metadata NULL for Berachain (no chain-specific event data)

with silver_events as (
    -- Reference: goldsky/silver/silver_berachain_events.sql
    -- Silver joins to transactions to get tx_from_address and tx_to_address
    select * from {{ ref("silver_berachain_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    {{ gold_columns('evm', 'events') }}
from silver_events
