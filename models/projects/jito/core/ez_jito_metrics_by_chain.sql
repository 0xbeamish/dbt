{{
    config(
        materialized='table',
        snowflake_warehouse='jito',
        database='jito',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

WITH
    jito_metrics AS (
        SELECT
            date
            , price
            , token_volume
            , market_cap
            , fdmc
            , block_infra_txns
            , block_infra_dau
            , lst_tvl
            , tvl
            , lst_fees
            , block_infra_fees
            , fees
            , foundation_fee_allocation
            , treasury_fee_allocation
            , other_fee_allocation
            , validator_fee_allocation
            , revenue
        FROM {{ ref('ez_jito_metrics') }}
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM jito_metrics)
            AND date < TO_DATE(SYSDATE())
    )

SELECT
    date_spine.date
    , 'solana' AS chain
    , 'jito' AS artemis_id

    --Standardized Metrics
    --Market Metrics
    , jito_metrics.price
    , jito_metrics.token_volume
    , jito_metrics.market_cap
    , jito_metrics.fdmc

    --Usage Metrics
    , jito_metrics.block_infra_txns
    , jito_metrics.block_infra_dau
    , jito_metrics.lst_tvl AS lst_tvl
    , jito_metrics.tvl AS tvl

    --Fee Metrics
    , jito_metrics.lst_fees
    , jito_metrics.block_infra_fees
    , jito_metrics.fees
    , jito_metrics.foundation_fee_allocation
    , jito_metrics.treasury_fee_allocation
    , jito_metrics.other_fee_allocation
    , jito_metrics.validator_fee_allocation

    -- Financial Metrics
    , jito_metrics.revenue
FROM date_spine
LEFT JOIN jito_metrics USING (date)