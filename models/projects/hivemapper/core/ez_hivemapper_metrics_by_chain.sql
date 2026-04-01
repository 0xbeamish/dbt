{{
    config(
        materialized="table",
        snowflake_warehouse="HIVEMAPPER",
        database="hivemapper",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    hivemapper_metrics AS (
        SELECT
            date
            , price
            , token_volume
            , market_cap
            , fdmc
            , dau
            , fees
            , service_fee_allocation
            , burned_fee_allocation
            , revenue
        FROM {{ ref('ez_hivemapper_metrics') }}
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM hivemapper_metrics)
            AND date < TO_DATE(SYSDATE())
    )

SELECT
    date_spine.date
    , 'solana' AS chain
    , 'hivemapper' AS artemis_id

    -- Standardized Metrics
    -- Market Metrics
    , hivemapper_metrics.price
    , hivemapper_metrics.token_volume
    , hivemapper_metrics.market_cap
    , hivemapper_metrics.fdmc

    -- Usage Metrics
    , hivemapper_metrics.dau

    -- Fees Metrics
    , hivemapper_metrics.fees
    , hivemapper_metrics.service_fee_allocation
    , hivemapper_metrics.burned_fee_allocation

    -- Financial Metrics
    , hivemapper_metrics.revenue AS passive_revenue
    , hivemapper_metrics.revenue

    -- Timestamp Columns
    , TO_TIMESTAMP_NTZ(CURRENT_TIMESTAMP()) AS created_on
    , TO_TIMESTAMP_NTZ(CURRENT_TIMESTAMP()) AS modified_on
FROM date_spine
LEFT JOIN hivemapper_metrics USING (date)