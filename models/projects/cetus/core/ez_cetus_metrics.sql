{{
    config(
        materialized="incremental",
        snowflake_warehouse="CETUS",
        database="cetus",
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
    spot_trading_volume AS (
        SELECT date, SUM(volume_usd) AS spot_dex_volumes
        FROM {{ ref("fact_cetus_spot_volume") }}
        GROUP BY 1
    )
    , spot_dau_txns AS (
        SELECT date, daily_dau AS dau, daily_txns AS txns
        FROM {{ ref("fact_cetus_spot_dau_txns") }}
        QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
    )
    , spot_fees_revenue AS (
        SELECT date, SUM(fees) AS fees, SUM(service_fee_allocation) AS service_fee_allocation, SUM(foundation_fee_allocation) AS foundation_fee_allocation
        FROM {{ ref("fact_cetus_spot_fees_revenue") }}
        GROUP BY 1
    )
    , tvl AS (
        SELECT date, SUM(tvl) AS tvl
        FROM {{ ref("fact_cetus_spot_tvl") }}
        GROUP BY 1
    )
    , date_spine AS (
        {{
            custom_date_spine(
                ctes_list=[
                    'spot_trading_volume',
                    'spot_dau_txns',
                    'spot_fees_revenue',
                    'tvl'
                ]
            )
        }}
    )
    , market_metrics AS ({{ get_coingecko_metrics("cetus-protocol") }})
select
    ds.date
    , 'cetus' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , spot_dau_txns.dau as spot_dau
    , spot_dau_txns.dau as dau
    , spot_dau_txns.txns as spot_txns
    , spot_dau_txns.txns as txns
    , spot_trading_volume.spot_dex_volumes as spot_volume
    , tvl.tvl as spot_tvl
    , tvl.tvl as tvl

    -- Fee Data
    , spot_fees_revenue.fees as fees
    , spot_fees_revenue.fees as spot_fees
    , spot_fees_revenue.foundation_fee_allocation as foundation_fee_allocation
    , spot_fees_revenue.service_fee_allocation as lp_fee_allocation

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN spot_trading_volume USING(date)
LEFT JOIN spot_dau_txns USING(date)
LEFT JOIN spot_fees_revenue USING(date)
LEFT JOIN tvl USING(date)
LEFT JOIN market_metrics USING(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())