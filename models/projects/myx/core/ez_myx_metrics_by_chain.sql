{# MYX Finance sunset 2026-05-19. See ez_myx_metrics.sql for context. #}
{{
    config(
        enabled=false,
        materialized="table",
        snowflake_warehouse="MYX",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH 
    trading_volume AS (
        SELECT 
            date
            , chain
            , SUM(trading_volume) AS perp_volume
        FROM {{ ref("fact_myx_trading_volume") }}
        GROUP BY 1, 2
    )
    , trading_fees AS (
        WITH cumulative_metrics AS (
            SELECT
                date
                , chain
                , SUM(cumulative_fees) AS cumulative_fees
                , SUM(cumulative_revenue) AS cumulative_revenue
                , SUM(cumulative_lp_fee_allocation) AS cumulative_lp_fee_allocation
                , SUM(cumulative_treasury_fee_allocation) AS cumulative_treasury_fee_allocation
            FROM {{ ref("fact_myx_fees_revenue") }}
            GROUP BY 1, 2
        )
        SELECT 
            date
            , chain
            , cumulative_fees - LAG(cumulative_fees) OVER (PARTITION BY chain ORDER BY date) AS perp_fees
            , cumulative_revenue - LAG(cumulative_revenue) OVER (PARTITION BY chain ORDER BY date) AS revenue
            , cumulative_lp_fee_allocation - LAG(cumulative_lp_fee_allocation) OVER (PARTITION BY chain ORDER BY date) AS lp_fee_allocation
            , cumulative_treasury_fee_allocation - LAG(cumulative_treasury_fee_allocation) OVER (PARTITION BY chain ORDER BY date) AS treasury_fee_allocation
        FROM cumulative_metrics
    )
    , tvl AS (
        SELECT 
            date
            , chain
            , SUM(tvl) AS tvl
        FROM {{ ref("fact_myx_tvl") }}
        GROUP BY 1, 2  
    )
    , date_chain_spine AS (
        SELECT 
            date
            , chain
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT chain FROM (
                                            SELECT DISTINCT chain FROM trading_volume 
                                            UNION
                                            SELECT DISTINCT chain FROM trading_fees 
                                            UNION 
                                            SELECT DISTINCT chain FROM tvl
                                            )
                    )
        WHERE date >= (SELECT MIN(date) FROM trading_volume)
        AND date < to_date(sysdate())
    )
    SELECT 
        date_chain_spine.date
        , date_chain_spine.chain

        -- Standardized Metrics

        -- Usage Data
        , LAST_VALUE(tvl.tvl IGNORE NULLS) OVER (
            PARTITION BY date_chain_spine.chain
            ORDER BY date_chain_spine.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS tvl
        , trading_volume.perp_volume

        -- Fee Data
        , trading_fees.perp_fees
        , trading_fees.lp_fee_allocation
        , trading_fees.treasury_fee_allocation

        -- Financial Statements
        , trading_fees.revenue
        , trading_fees.revenue AS earnings
    FROM date_chain_spine
    LEFT JOIN trading_volume USING (date, chain)
    LEFT JOIN trading_fees USING (date, chain)
    LEFT JOIN tvl USING (date, chain)
