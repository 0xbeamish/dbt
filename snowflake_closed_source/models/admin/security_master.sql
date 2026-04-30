{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse='PRODUCT_ANALYTICS'
    )
}}
SELECT
    d.artemis_id AS asset_name,
    d.coingecko_id AS coingecko_id,
    d.symbol AS symbol,
    a.description AS changelog_entry,
    a.date AS changelog_entry_date,
    a.created_on AS changelog_entry_created_on,
    a.modified_on AS changelog_entry_modified_on,
    b.methodology AS metric_methodology,
    c.name AS metric_name,
    c.description AS metric_description,
    b.description AS advanced_description,
    c.granularity AS metric_granularity
FROM {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGASSETMETRICSCHANGELOG") }} a
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGASSETMETRICS") }} b
    ON a.asset_metric_id = b.id
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_CATALOGMETRICS") }} c
    ON b.metric_id = c.id
INNER JOIN {{ source("ARTEMIS_REPLICATED", "CORE_ASSET") }} d
    ON b.asset_id = d.id
ORDER BY 
    changelog_entry_date DESC
