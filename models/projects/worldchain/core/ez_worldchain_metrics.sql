{{
    config(
        materialized="incremental",
        snowflake_warehouse="WORLDCHAIN",
        database="worldchain",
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
    fundamental_data as (
        select
            date
            , daa
            , txns
            , fees
            , fees_native
            , cost
            , cost_native
            , revenue
            , revenue_native
        from {{ ref("fact_worldchain_fundamental_metrics") }}
    )
    , market_data as ({{ get_coingecko_metrics('worldcoin-wld') }})
    , dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_worldchain_daily_dex_volumes") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'market_data',
                'dex_volumes'
            ]
        ) }}
    )

select
    date_spine.date
    , 'worldchain' as artemis_id

    -- Standardized Metrics
    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume
    -- Usage Metrics
    , fundamental_data.daa as chain_dau
    , fundamental_data.daa as dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns
    , dex_volumes.dex_volumes as chain_spot_volume

    -- Fees Metrics
    , fundamental_data.fees as chain_fees
    , fundamental_data.fees
    , fundamental_data.fees_native
    , fundamental_data.cost as l1_fee_allocation
    , fundamental_data.cost_native as l1_fee_allocation_native
    , fundamental_data.revenue as foundation_fee_allocation
    , fundamental_data.revenue_native as foundation_fee_allocation_native

    -- Financial Metrics
    , fundamental_data.revenue as passive_revenue
    , fundamental_data.revenue
    , fundamental_data.revenue_native

    -- Other Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Legacy Metrics
    , dex_volumes.adjusted_dex_volumes
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join fundamental_data using (date)
left join market_data using (date)
left join dex_volumes using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
