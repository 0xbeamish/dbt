{{
    config(
        materialized="view",
        snowflake_warehouse="TRON",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_tron_stablecoin_transfers")}}