{{
    config(
        materialized="table",
        snowflake_warehouse="SUN",
        database="SUN",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

WITH tvl_data AS (
    SELECT
        date,
        chain,
        SUM(tvl_usd) as tvl_usd
    FROM {{ ref("fact_sun_dex_tvl") }}
    GROUP BY date, chain
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'tvl_data'
    ], column_name='chain') }}
)

SELECT
    date_spine.date,
    'sunswap' AS artemis_id,
    date_spine.chain,
    tvl_data.tvl_usd AS tvl
FROM date_spine
LEFT JOIN tvl_data using (date, chain)
ORDER BY date_spine.date DESC, date_spine.chain
