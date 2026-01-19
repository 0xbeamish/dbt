{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="echo",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

/*
Echo metrics by chain
- Currently only deployed on Aptos
*/

SELECT
    date,
    'echo' AS artemis_id,
    'aptos' AS chain,
    tvl
FROM {{ ref('fact_echo_tvl') }}
WHERE date < CURRENT_DATE()
