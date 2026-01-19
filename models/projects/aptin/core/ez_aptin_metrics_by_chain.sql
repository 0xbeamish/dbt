{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="aptin",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

/*
Aptin Finance metrics by chain
- Currently only deployed on Aptos
*/

SELECT
    date,
    'aptin' AS artemis_id,
    'aptos' AS chain,
    tvl
FROM {{ ref('fact_aptin_tvl') }}
WHERE date < CURRENT_DATE()
