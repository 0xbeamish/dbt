{{
    config(
        materialized="view",
        snowflake_warehouse="BSC_MD",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_bsc_stablecoin_transfers")}}