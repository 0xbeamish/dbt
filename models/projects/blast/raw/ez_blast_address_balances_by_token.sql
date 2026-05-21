{{
    config(
        materialized="view",
        snowflake_warehouse="BLAST",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        enabled=false
    )
}}

select * from {{ ref("fact_blast_address_balances_by_token") }}