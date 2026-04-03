{{ config(
    materialized="incremental",
    snowflake_warehouse="WORMHOLE",
    database="WORMHOLE",
    schema="core",
    alias="ez_metrics",
    incremental_strategy="merge",
    unique_key="date",
    on_schema_change="append_new_columns",
    merge_update_columns=var("backfill_columns", []),
    merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
    full_refresh=var("full_refresh", false),
    group="ez_metrics",
    tags=["ez_metrics", "ai_agent_enabled", "production"]
) }}

{% set backfill_date = var("backfill_date", None) %}

with txns_data as (
    select
        date
        , coalesce(txns, 0) as txns
    from {{ ref("fact_wormhole_txns") }}
)
, daa as (
    select
        date
        , coalesce(bridge_daa, 0) as bridge_daa
    from {{ ref("fact_wormhole_bridge_daa_gold") }}
)
, bridge_volume as (
    select date, sum(coalesce(bridge_volume, 0)) as bridge_volume, sum(coalesce(fees, 0)) as fees
    from {{ ref("fact_wormhole_bridge_volume_gold") }}
    group by 1
)
, bridge_flows as (
    select date, SUM(inflow) as inflow, SUM(outflow) as outflow
    from {{ ref("fact_wormhole_bridge_volume_gold") }}
    where chain is not null
    group by 1
)
, supply_data as (
    select
        date
        , premine_unlocks_native
        , net_supply_change_native
        , circulating_supply_native
    from {{ ref("fact_wormhole_supply_data") }}
)
, market_metrics as ({{ get_coingecko_metrics("wormhole") }})
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'txns_data',
            'daa',
            'bridge_volume',
            'bridge_flows',
            'supply_data',
            'market_metrics'
        ]
    ) }}
)

select
    date_spine.date
    , 'wormhole' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Usage Data
    , daa.bridge_daa as bridge_dau
    , daa.bridge_daa as dau
    , txns_data.txns as bridge_txns
    , txns_data.txns as txns
    , bridge_volume.bridge_volume as bridge_volume
    , bridge_flows.inflow
    , bridge_flows.outflow

    -- Fee Data
    , bridge_volume.fees as fees
    , bridge_volume.fees as bridge_fees

    -- Supply Data
    , supply_data.premine_unlocks_native
    , supply_data.net_supply_change_native
    , supply_data.circulating_supply_native

    -- Token Turnover/Other Metrics
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join txns_data using (date)
left join daa using (date)
left join bridge_volume using (date)
left join bridge_flows using (date)
left join market_metrics using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
