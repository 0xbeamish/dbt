{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="echelon",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

/*
Echelon Market metrics by chain
- Currently only deployed on Aptos
*/

SELECT
    date,
    'echelon' AS artemis_id,
    'aptos' AS chain,
    tvl
FROM {{ ref('fact_echelon_tvl') }}
WHERE date < CURRENT_DATE()
