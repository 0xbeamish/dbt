{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
        database="KALSHI",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with kalshi_data as (
    SELECT
        date,
        category,
        spot_volume,
        open_interest,
        contracts_traded,
        spot_txns,
        active_markets
    FROM {{ ref("fact_kalshi_metrics_by_category") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['kalshi_data'], column_name='category') }}
)

SELECT
    date_spine.date,
    date_spine.category,
    kalshi_data.spot_volume,
    kalshi_data.open_interest,
    kalshi_data.contracts_traded,
    kalshi_data.spot_txns,
    kalshi_data.active_markets
FROM date_spine
LEFT JOIN kalshi_data using (date, category)