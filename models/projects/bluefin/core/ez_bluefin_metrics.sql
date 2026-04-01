{{
    config(
        materialized="incremental",
        snowflake_warehouse="BLUEFIN",
        database="bluefin",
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

WITH
    perp_trading_volume AS (
        SELECT date, SUM(trading_volume) AS trading_volume
        FROM {{ ref("fact_bluefin_trading_volume_silver") }}
        GROUP BY 1
    )
    , spot_trading_volume AS (
        SELECT date, SUM(volume_usd) AS spot_dex_volumes
        FROM {{ ref("fact_bluefin_spot_volumes") }}
        GROUP BY 1
    )
    , spot_dau_txns AS (
        SELECT date, daily_dau AS dau, daily_txns AS txns
        FROM {{ ref("fact_bluefin_spot_dau_txns") }}
        QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
    )
    , spot_fees_revenue AS (
        SELECT date, SUM(fees) AS fees, SUM(foundation_fee_allocation) AS foundation_fee_allocation, SUM(service_fee_allocation) AS service_fee_allocation
        FROM {{ ref("fact_bluefin_spot_fees_revenue") }}
        GROUP BY 1
    )
    , tvl AS (
        SELECT date, SUM(tvl) AS tvl
        FROM {{ ref("fact_bluefin_spot_tvl") }}
        GROUP BY 1
    )
    , date_spine AS (
        {{
            custom_date_spine(
                ctes_list=[
                    'perp_trading_volume',
                    'spot_trading_volume',
                    'spot_dau_txns',
                    'spot_fees_revenue',
                    'tvl'
                ]
            )
        }}
    )
    , market_data AS ({{ get_coingecko_metrics("bluefin") }})
select
    ds.date
    , 'bluefin' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , spot_dau_txns.dau AS spot_dau
    , spot_dau_txns.dau
    , spot_dau_txns.txns AS spot_txns
    , spot_dau_txns.txns
    , perp_trading_volume.trading_volume AS perp_volume
    , spot_trading_volume.spot_dex_volumes AS spot_volume
    , tvl.tvl AS spot_tvl
    , tvl.tvl

    -- Fee Data
    , spot_fees_revenue.fees AS spot_fees
    , spot_fees_revenue.fees
    , spot_fees_revenue.foundation_fee_allocation
    , spot_fees_revenue.service_fee_allocation AS lp_fee_allocation

    -- Turnover Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN perp_trading_volume USING(date)
LEFT JOIN spot_trading_volume USING(date)
LEFT JOIN spot_dau_txns USING(date)
LEFT JOIN spot_fees_revenue USING(date)
LEFT JOIN tvl USING(date)
LEFT JOIN market_data USING(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())