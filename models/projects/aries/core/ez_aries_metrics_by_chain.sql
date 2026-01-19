{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="aries",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

/*
Aries Markets metrics by chain
- Currently only deployed on Aptos
*/

SELECT
    date,
    'aries' AS artemis_id,
    'aptos' AS chain,
    tvl
FROM {{ ref('fact_aries_tvl') }}
WHERE date < CURRENT_DATE()
