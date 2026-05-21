{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse='PRODUCT_ANALYTICS',
        tags=["ai_agent_enabled"]
    )
}}
SELECT
    d.artemis_id,
    ANY_VALUE(d.coingecko_id) AS coingecko_id,
    ANY_VALUE(d.symbol) AS symbol,
    c.name AS metric_name,
    ANY_VALUE(b.methodology) AS methodology,
    ANY_VALUE(b.description) AS description,
    MIN_BY(a.snowflake_record_created_on, artemis_id || metric_name) AS created_on,
    MAX_BY(a.snowflake_record_modified_on, artemis_id || metric_name) AS modified_on
FROM {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGCACHE") }} a
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGASSETMETRICS") }} b
    ON a.asset_metric_id = b.id
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGMETRICS") }} c
    ON b.metric_id = c.id
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_ASSET") }} d
    ON b.asset_id = d.id
GROUP BY
    d.artemis_id, c.name
ORDER BY
    1,2,3,4