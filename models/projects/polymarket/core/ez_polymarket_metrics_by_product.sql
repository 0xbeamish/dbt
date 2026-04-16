{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="polymarket",
        schema="core",
        alias="ez_metrics_by_product",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH defi_metrics AS (
    SELECT
        m.date,
        'defi' AS product,
        m.volume AS spot_volume,
        m.txns AS spot_txns,
        m.open_interest,
        f.fees
    FROM {{ ref("fact_polymarket_metrics") }} m
    LEFT JOIN {{ ref("fact_polymarket_fees_revenue") }} f USING (date)
),

us_metrics AS (
    SELECT
        date,
        'us' AS product,
        volume AS spot_volume,
        txns AS spot_txns,
        open_interest,
        fees
    FROM {{ ref("fact_polymarket_us_metrics") }}
),

combined AS (
    SELECT * FROM defi_metrics
    UNION ALL
    SELECT * FROM us_metrics
),

date_spine AS (
    {{ custom_date_spine(ctes_list=['combined'], column_name='product') }}
)

SELECT
    date_spine.date,
    date_spine.product,
    combined.spot_volume,
    combined.spot_txns,
    combined.open_interest,
    combined.fees
FROM date_spine
LEFT JOIN combined USING (date, product)
