{{
    config(
        materialized="view",
        snowflake_warehouse="STELLAR",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_stellar_stablecoin_transfers")}}