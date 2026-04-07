{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_PLUME_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PLUME_SMALL', 'NEXTGEN_PLUME_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="PLUME",
    group="plume"
) }}

-- Gold layer: Production-grade EVM events (incremental, from Silver)
-- Silver layer active - enriches with tx_from/tx_to addresses via join to transactions
-- Column schema: gold_columns('evm', 'events')

with silver_events as (
    select * from {{ ref("silver_plume_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'events') }}
from silver_events
