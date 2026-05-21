{{
    config(
        materialized="view",
        snowflake_warehouse="SOLANA",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_solana_stablecoin_transfers")}}