{{
    config(
        materialized="incremental",
        snowflake_warehouse="WORLD_LIBERTY_FINANCIAL",
        database="WORLD_LIBERTY_FINANCIAL",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with 
    revenue as (
        select
            date
            , revenue
        from {{ ref("fact_world_liberty_financial_revenue") }}
    )
    , supply_data as (
        select
            date
            , total_supply_native
            , outstanding_supply_native
            , circulating_supply_native
        from {{ ref("fact_world_liberty_financial_supply_data") }}
    )
    , market_metrics as ({{ get_coingecko_metrics("world-liberty-financial") }})
    , stablecoin_issuer_metrics as ({{ get_stablecoin_metrics_by_issuer(('USD1',), 'world_liberty_financial') }})
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date >= '2025-08-25' and date < to_date(sysdate())
    )

select
    date_spine.date as date
    , 'world_liberty_financial' as artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price as price
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    , market_metrics.token_volume as token_volume

    -- Financial Statements
    , coalesce(revenue.revenue, 0) as passive_revenue
    , coalesce(revenue.revenue, 0) as revenue

    -- Supply Data
    , supply_data.total_supply_native
    , supply_data.outstanding_supply_native
    , supply_data.circulating_supply_native

    -- Stablecoin Issuer Metrics
    , stablecoin_issuer_metrics.stablecoin_total_supply
    , stablecoin_issuer_metrics.stablecoin_txns
    , stablecoin_issuer_metrics.stablecoin_dau
    , stablecoin_issuer_metrics.stablecoin_transfer_volume
    , stablecoin_issuer_metrics.stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.artemis_stablecoin_txns
    , stablecoin_issuer_metrics.artemis_stablecoin_dau
    , stablecoin_issuer_metrics.artemis_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.p2p_stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_txns
    , stablecoin_issuer_metrics.p2p_stablecoin_dau
    , stablecoin_issuer_metrics.p2p_stablecoin_transfer_volume

    -- Turnover Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join supply_data using(date)
left join market_metrics using(date)
left join revenue using(date)
left join stablecoin_issuer_metrics using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())