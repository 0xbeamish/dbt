{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="echelon",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
Echelon Market metrics by chain
- Currently only deployed on Aptos
*/

WITH tvl_data AS (
    SELECT
        date,
        tvl
    FROM {{ ref('fact_echelon_tvl') }}
)
, date_spine AS (
    SELECT
        date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT MIN(date) FROM tvl_data)
        AND date < TO_DATE(SYSDATE())
)

SELECT
    date_spine.date,
    'echelon' AS artemis_id,
    'aptos' AS chain,
    tvl_data.tvl
FROM date_spine
LEFT JOIN tvl_data USING (date)
