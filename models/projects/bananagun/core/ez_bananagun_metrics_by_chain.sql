{{
    config(
        materialized='table',
        snowflake_warehouse='BANANAGUN',
        database='BANANAGUN',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with metrics as (
    SELECT *
    FROM {{ ref('fact_bananagun_all_metrics') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['metrics'],
        column_name='chain'
    ) }}
)

SELECT
    date_spine.date
    , date_spine.chain
    , coalesce(metrics.trading_volume, 0) as trading_volume

    --Standardized Metrics

    -- Aggregator Metrics
    , coalesce(metrics.dau, 0) AS aggregator_dau
    , coalesce(metrics.daily_txns, 0) AS aggregator_txns
    , coalesce(metrics.fees_usd, 0) AS aggregator_revenue
    , coalesce(metrics.trading_volume, 0) AS aggregator_volume

    -- Cash Flow Metrics
    , coalesce(metrics.fees_usd, 0) AS fees
    , coalesce(metrics.fees_usd, 0) * 0.6 AS treasury_fee_allocation
    , coalesce(metrics.fees_usd, 0) * 0.4 AS token_fee_allocation
FROM date_spine
LEFT JOIN metrics using (date, chain)
ORDER BY date_spine.date DESC