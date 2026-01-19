{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="hyperion",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

/*
Hyperion DEX metrics by chain
- Currently only deployed on Aptos
*/

SELECT
    date,
    'hyperion' AS artemis_id,
    'aptos' AS chain,
    tvl
FROM {{ ref('fact_hyperion_tvl') }}
WHERE date < CURRENT_DATE()
