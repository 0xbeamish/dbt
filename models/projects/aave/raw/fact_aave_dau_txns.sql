{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT
    date
    , sum(dau) as dau
    , sum(transactions) as txns
FROM 
{{ ref('all_chains_gas_dau_txns_by_application')}}
WHERE namespace = 'aave'
group by 1
