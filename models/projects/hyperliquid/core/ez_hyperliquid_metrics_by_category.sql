{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


WITH OI as (
    SELECT
        date,
        SPLIT_PART(symbol, ':', 2) AS symbol,
        MAX(open_interest) as open_interest,
        MAX(funding_rate) as funding_rate
    FROM {{ ref('fact_hyperliquid_oi_and_funding_custom_dexs') }}
    group by 1, 2
),
fees_and_volume as (
    SELECT
        date,
        base_asset_clean as symbol,
        SUM(fees) as fees,
        SUM(volume) as volume
    FROM {{ ref('fact_hyperliquid_hip3_metrics') }}
    GROUP BY 1, 2
)
, hyperliquid_data as (
    SELECT
        fees_and_volume.date,
        fees_and_volume.symbol as category,
        SUM(fees_and_volume.fees) as perp_fees,
        SUM(fees_and_volume.volume) as perp_volume,
        SUM(open_interest) as open_interest,
        SUM(funding_rate) as funding_rate
    FROM fees_and_volume
    LEFT JOIN OI ON OI.date = fees_and_volume.date AND OI.symbol = fees_and_volume.symbol
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['hyperliquid_data'], column_name='category') }}
)

SELECT
    date_spine.date,
    date_spine.category,
    hyperliquid_data.perp_fees,
    hyperliquid_data.perp_volume,
    hyperliquid_data.open_interest,
    hyperliquid_data.funding_rate
FROM date_spine
LEFT JOIN hyperliquid_data using (date, category)