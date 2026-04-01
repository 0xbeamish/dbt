{{
    config(
        materialized="table",
        snowflake_warehouse="SUN",
        database="SUN",
        schema="core",
        alias="ez_metrics_by_version",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

WITH tvl_data AS (
    SELECT
        f.date,
        f.version,
        sum(f.tvl_usd) AS tvl_usd
    FROM {{ ref("fact_sun_dex_tvl") }} f
    GROUP BY 1,2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['tvl_data'], column_name='version') }}
)


SELECT
    date_spine.date,
    'sunswap' AS artemis_id,
    date_spine.version,
    tvl_data.tvl_usd AS tvl
FROM date_spine
LEFT JOIN tvl_data using (date, version)