{{
    config(
        materialized="incremental",
        snowflake_warehouse="TEZOS",
        database="tezos",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fees_metrics as (
        select date, gross_emissions_native, fees_native, total_rewards_native
        from {{ ref("fact_tezos_fees") }}
    ),
    supply_metrics as (
        select date, max_supply_native, total_supply_native, circulating_supply_native, outstanding_supply_native
        from {{ ref("fact_tezos_supply") }}
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from fees_metrics) and to_date(sysdate())
    )
    , market_metrics as ({{ get_coingecko_metrics("tezos") }})
select
    date_spine.date as date
    , 'tezos' as artemis_id

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Fee Data
    , fees_metrics.fees_native as fees_native
    , fees_metrics.fees_native * market_metrics.price as fees

    -- Financial Statement
    , fees_metrics.fees_native as revenue_native
    , fees_metrics.fees_native * market_metrics.price as active_revenue -- validators/delegators (bakers)
    , 0 as passive_revenue
    , fees_metrics.fees_native * market_metrics.price + passive_revenue as revenue

    -- Supply Data
    , fees_metrics.gross_emissions_native as gross_emissions_native
    , fees_metrics.gross_emissions_native * market_metrics.price as gross_emissions
    , supply_metrics.max_supply_native as max_supply_native
    , supply_metrics.total_supply_native as total_supply_native
    , supply_metrics.circulating_supply_native as circulating_supply_native
    , supply_metrics.outstanding_supply_native as outstanding_supply_native

    -- Token Turnover/Other Data    
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fees_metrics using (date)
left join supply_metrics using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())