{{
    config(
        materialized="view",
        snowflake_warehouse="CELO",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_celo_stablecoin_transfers")}}