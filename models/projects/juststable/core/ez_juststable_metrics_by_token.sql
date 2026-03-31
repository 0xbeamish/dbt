{{
    config(
        materialized="table",
        snowflake_warehouse="JUSTSTABLE",
        database="juststable",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics", "ai_agent_enabled"],
        group="ez_metrics",
    )
}}

WITH juststable_tvl AS (
    SELECT
        date
        , c.symbol as token
        , SUM(balance) AS tvl
    FROM {{ ref("fact_juststable_tvl_by_address") }}
    JOIN {{ ref("dim_coingecko_token_map") }} c using(contract_address)
    GROUP BY 1, 2
)

SELECT
    date
    , token
    , 'juststable' AS artemis_id
    , tvl
FROM juststable_tvl
WHERE date < TO_DATE(SYSDATE())
