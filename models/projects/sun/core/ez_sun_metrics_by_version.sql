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
        f.tvl_usd,
        f.chain
    FROM {{ ref("fact_sun_dex_tvl") }} f
),


SELECT
    date,
    'sunswap' AS artemis_id,
    version,
    tvl_usd AS tvl
FROM tvl_data