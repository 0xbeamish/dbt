{{
    config(
        materialized="table",
        snowflake_warehouse="SUN",
        database="SUN",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"]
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

SELECT
    date,
    'sunswap' AS artemis_id,
    chain,
    tvl_usd AS tvl
FROM tvl_data
WHERE date < TO_DATE(SYSDATE())
ORDER BY date DESC, chain
