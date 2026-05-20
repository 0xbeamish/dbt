{# MYX Finance sunset 2026-05-19. Token assessed as fraudulent;
   coverage retired from S&P index universe.
   Reversible: flip to enabled=true if reassessed. #}
{{
    config(
        enabled=false,
        materialized="incremental",
        snowflake_warehouse="MYX",
        database='RESULTS',
        schema='EZ_METRICS',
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

WITH 
    trading_volume AS (
        SELECT 
            date
            , SUM(trading_volume) AS perp_volume
        FROM {{ ref("fact_myx_trading_volume") }}
        GROUP BY 1
    )
    , trading_fees AS (
        WITH cumulative_metrics AS (
            SELECT
                date
                , SUM(cumulative_fees) AS cumulative_fees
                , SUM(cumulative_revenue) AS cumulative_revenue
                , SUM(cumulative_lp_fee_allocation) AS cumulative_lp_fee_allocation
                , SUM(cumulative_treasury_fee_allocation) AS cumulative_treasury_fee_allocation
            FROM {{ ref("fact_myx_fees_revenue") }}
            GROUP BY 1
        )
        SELECT 
            date
            , cumulative_fees - LAG(cumulative_fees) OVER (ORDER BY date) AS perp_fees
            , cumulative_revenue - LAG(cumulative_revenue) OVER (ORDER BY date) AS revenue
            , cumulative_lp_fee_allocation - LAG(cumulative_lp_fee_allocation) OVER (ORDER BY date) AS lp_fee_allocation
            , cumulative_treasury_fee_allocation - LAG(cumulative_treasury_fee_allocation) OVER (ORDER BY date) AS treasury_fee_allocation
        FROM cumulative_metrics
    )
    , market_data AS ({{ get_coingecko_metrics("myx-finance") }})
    , supply_data AS (
        SELECT 
            date
            , total_supply_native
            , issued_supply_native
            , circulating_supply_native
        FROM {{ ref("fact_myx_supply_data") }}
    )
    , date_spine AS (
        SELECT 
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM {{ ref("fact_myx_trading_volume") }})
        AND date < to_date(sysdate())
    )
    , ff_tvl AS (
        WITH 
            tvl_series AS (
                SELECT
                    date
                    , SUM(tvl) AS tvl
                FROM pc_dbt_db.prod.fact_myx_tvl
                GROUP BY 1
                ORDER BY 1 DESC
            )
        SELECT
            ds.date
            , LAST_VALUE(ts.tvl IGNORE NULLS) OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS tvl
        FROM date_spine ds
        LEFT JOIN tvl_series ts USING (date)
    )
    SELECT 
        date_spine.date
        , 'myx' AS artemis_id

        -- Standardized Metrics

        -- Market Data
        , market_data.price
        , market_data.market_cap
        , market_data.fdmc
        , market_data.token_volume

        -- Usage Data
        , ff_tvl.tvl
        , trading_volume.perp_volume

        -- Fee Data
        , trading_fees.perp_fees
        , trading_fees.perp_fees AS fees
        , trading_fees.lp_fee_allocation
        , trading_fees.treasury_fee_allocation

        -- Financial Statements
        , trading_fees.revenue
        , trading_fees.revenue AS earnings

        -- Supply Data
        , supply_data.total_supply_native
        , supply_data.issued_supply_native AS outstanding_supply_native
        , supply_data.circulating_supply_native

        -- Turnover Metrics
        , market_data.token_turnover_circulating
        , market_data.token_turnover_fdv

        -- timestamp columns
        , sysdate() as created_on
        , sysdate() as modified_on
    FROM date_spine
    LEFT JOIN trading_volume USING (date)
    LEFT JOIN trading_fees USING (date)
    LEFT JOIN ff_tvl USING (date)
    LEFT JOIN market_data USING (date)
    LEFT JOIN supply_data USING (date)
    WHERE true
    {{ ez_metrics_incremental('date_spine.date', backfill_date) }}
    AND date_spine.date < to_date(sysdate())

