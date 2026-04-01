{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADER_JOE",
        database="trader_joe",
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
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with protocol_data as (
    select
        date
        -- Standardized Metrics
        , sum(spot_dau) as spot_dau
        , sum(spot_fees) as spot_fees
        , sum(spot_txns) as spot_txns
        , sum(spot_volume) as spot_volume
        , sum(tvl) as tvl
        , sum(fees) as fees
        , sum(gas_cost_native) as gas_cost_native
        , sum(gas_cost) as gas_cost
        , sum(number_of_swaps) as number_of_swaps

    from {{ ref("ez_trader_joe_metrics_by_chain") }}
    group by 1
)
, supply_data as (
    select
        date
        , coalesce(premine_unlocks_native, 0) as premine_unlocks_native
        , coalesce(gross_emissions_native, 0) as gross_emissions_native
        , coalesce(burns_native, 0) as burns_native
        , coalesce(net_supply_change_native, 0) as net_supply_change_native
        , coalesce(circulating_supply_native, 0) as circulating_supply_native
    from {{ ref("fact_trader_joe_supply_data") }}
)
, token_incentives as (
    select
        date
        , sum(coalesce(amount_usd, 0)) as token_incentives
    from {{ ref("fact_trader_joe_token_incentives") }}
    group by date
)
, date_spine as (
    select
        date
    from {{ ref('dim_date_spine') }}
    where date between (select min(date) from protocol_data) and to_date(sysdate())
)
, market_metrics as (
    {{ get_coingecko_metrics("joe") }}
)

select
    date_spine.date
    , 'trader_joe' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , protocol_data.spot_dau
    , protocol_data.spot_dau as dau
    , protocol_data.spot_txns
    , protocol_data.spot_txns as txns
    , protocol_data.spot_volume
    , protocol_data.tvl

    -- Fee Data
    , protocol_data.spot_fees as spot_fees
    , protocol_data.fees as fees

    -- Financial Statement
    , supply_data.burns_native as revenue_native
    , supply_data.burns_native * market_metrics.price as passive_revenue
    , fees * 0.0005 as active_revenue
    , passive_revenue + active_revenue as revenue
    , token_incentives.token_incentives
    , revenue - token_incentives.token_incentives as earnings

    -- LFJ Token Supply Data
    , supply_data.premine_unlocks_native
    , supply_data.gross_emissions_native
    , supply_data.burns_native
    , supply_data.circulating_supply_native

    -- Token Turnover/Other Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Bespoke Metrics
    , protocol_data.gas_cost_native
    , protocol_data.gas_cost
    , protocol_data.number_of_swaps

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join protocol_data using(date)
left join market_metrics using(date)
left join token_incentives using(date)
left join supply_data using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
