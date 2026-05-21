{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT block_timestamp
     , transaction_hash
     , SUM(tab) AS value
FROM {{ref('fact_vow_fess')}}
GROUP BY block_timestamp
    , transaction_hash