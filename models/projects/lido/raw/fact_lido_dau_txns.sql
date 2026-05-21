{{
    config(
        materialized="incremental",
        snowflake_warehouse="LIDO",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        unique_key="date",
    )
}}

SELECT
    date
    , sum(dau) as dau
    , sum(transactions) as txns
FROM 
{{ ref('all_chains_gas_dau_txns_by_application')}}
WHERE namespace = 'lido'
group by 1