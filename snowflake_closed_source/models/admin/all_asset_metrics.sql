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
    d.coingecko_id,
    d.symbol,
    c.name AS metric_name,
    c.aggregation_type,
    c.granularity,
    c.dimension_type,
    c.unit,
    COALESCE(NULLIF(a.dimension, ''), 'TOTAL') AS cache_dimension,
    a.date,   
    a.val AS metric_value,
    a.snowflake_record_created_on AS created_on,
    a.snowflake_record_modified_on AS modified_on
FROM {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGCACHE") }} a
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGASSETMETRICS") }} b
    ON a.asset_metric_id = b.id
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGMETRICS") }} c
    ON b.metric_id = c.id
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_ASSET") }} d
    ON b.asset_id = d.id
