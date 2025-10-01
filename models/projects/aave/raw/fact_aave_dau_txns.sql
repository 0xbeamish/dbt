{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_dau_txns",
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
