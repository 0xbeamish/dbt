{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNICHAIN",
        database="unichain",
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

with
    fundamental_metrics as (
        select
            date
            , txns
            , daa
            , fees_native
            , fees
            , cost
            , cost_native
            , revenue
            , revenue_native
        from {{ ref("fact_unichain_fundamental_metrics") }}
    )
    , market_metrics as ({{ get_coingecko_metrics('uniswap') }})
    , unichain_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_unichain_daily_dex_volumes") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_metrics',
                'market_metrics',
                'unichain_dex_volumes'
            ]
        ) }}
    )

select
    date_spine.date
    , unichain_dex_volumes.dex_volumes

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , fundamental_metrics.txns as chain_txns
    , fundamental_metrics.txns as txns
    , fundamental_metrics.daa as chain_dau
    , fundamental_metrics.daa as dau
    , unichain_dex_volumes.dex_volumes as chain_spot_volume
    , unichain_dex_volumes.adjusted_dex_volumes as chain_spot_volume_adjusted

    -- Fee Data
    , fundamental_metrics.fees_native as fees_native
    , fundamental_metrics.fees as fees
    , fundamental_metrics.cost as l1_fee_allocation
    , fundamental_metrics.cost_native as l1_fee_allocation_native
    , fundamental_metrics.revenue as foundation_fee_allocation
    , fundamental_metrics.revenue_native as foundation_fee_allocation_native

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_metrics using (date)
left join market_metrics using (date)
left join unichain_dex_volumes using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
