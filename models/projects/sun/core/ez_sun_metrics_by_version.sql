{{
    config(
        materialized="table",
        snowflake_warehouse="SUN",
        database="SUN",
        schema="core",
        alias="ez_metrics_by_version",
        tags=["ez_metrics"]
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


SELECT
    date,
    'sunswap' AS artemis_id,
    version,
    tvl_usd AS tvl
FROM tvl_data
WHERE date < to_date(sysdate())