{{
    config(
        snowflake_warehouse="COMMON",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        materialized='view'
    )
}}

SELECT 
    *
FROM {{ ref("all_chains_gas_dau_txns_by_category_v2") }}
